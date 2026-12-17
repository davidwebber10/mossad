import AppKit
import MossadCore
import UniformTypeIdentifiers

/// What the lists of a page hold, read from their files off the main thread, for the offers of a place.
struct ExportLists: Equatable {
    var tasks = false, bookmarks = false, weekly = false
}

/// Export of what a page shows: the offers of the window's place, the save panel, and the file. Only the panel
/// and the alert are on the main actor; the export is made and written off it.
extension AppController {
    var exportOffers: [ExportOffer] {
        let place = currentPlace
        return ExportCatalog.offers(place: place, facts: exportFacts(place))
    }

    /// Only the facts of the section that shows: the menus read the offers on every change of the controller.
    private func exportFacts(_ place: NavigationPlace) -> ExportFacts {
        var facts = ExportFacts()
        switch section {
        case .meetings:
            if let id = place.item {
                if let r = meetings.first(where: { $0.id == id }) {
                    if r.status == .written { facts.meeting = .written(actionItems: !r.actionItems.isEmpty, transcript: !r.utterances.isEmpty) }
                } else if calendarUpcoming.contains(where: { $0.id == id }) {
                    facts.meeting = .upcoming
                }
            }
            facts.hasMeetings = meetings.contains { $0.status == .written }
        case .analytics:
            // The report's own rule of the period's meetings (`AnalyticsReport`): a period with none has nothing to export.
            let period = analyticsInterval
            facts.hasMeetings = meetings.contains { $0.status == .written && period.contains($0.start) && $0.ownerPresent == true }
        case .people:
            facts.personFirstName = place.item.map { firstName(navigationPeople.name(of: $0) ?? $0) }
            facts.hasPeople = !library.profiles.isEmpty
        case .recurring:
            facts.seriesOpen = series.series(place.item) != nil
            facts.hasSeries = !series.all.isEmpty
        case .commitments:
            facts.hasTasks = exportLists.tasks
        case .bookmarks:
            facts.hasBookmarks = exportLists.bookmarks
        case .shares:
            // A link that is stopping is not on the page.
            facts.hasShares = shareBook.links.contains { $0.stopping != true } || !(sharesRemote ?? []).isEmpty
        case .coach:
            facts.hasWeekly = coachPage == .weekly && exportLists.weekly
            if coachPage == .goals {
                // The Goals page's own rule for its empty state.
                let goals = shownCoachProfile.goalHistory
                facts.hasGoals = goals.current != nil || !goals.offered.isEmpty || !goals.ended.isEmpty || !goals.finished.isEmpty
            }
        case .chat:
            facts.chatOpen = place.item != nil
        default:
            break
        }
        return facts
    }

    /// Reads the lists that live in files, for the section that shows.
    func refreshExportLists() async {
        let section = section, paths = paths, records = meetings
        guard [.commitments, .bookmarks, .coach].contains(section) else { return }
        let lists = await Task.detached(priority: .utility) { () -> ExportLists in
            var lists = ExportLists()
            switch section {
            case .commitments:
                lists.tasks = !((try? CommitmentBook.load(from: paths.commitments))?.visible.isEmpty ?? true)
            case .bookmarks:
                lists.bookmarks = BookmarkIndex.count(BookmarkIndex.groups(records)) > 0
            default:
                lists.weekly = !WeeklyDigest.waiting(in: paths.coach).isEmpty
            }
            return lists
        }.value
        if exportLists != lists { exportLists = lists }
    }

    /// The request of an offer, with what the page shows now: the Analytics period, and the order of a list.
    func exportRequest(_ offer: ExportOffer) -> ExportRequest {
        var request = ExportRequest(kind: offer.kind, item: offer.item)
        switch offer.kind {
        case .analyticsReport, .analyticsMeetings: request.period = analyticsInterval
        case .meetingList: request.listed = shownMeetingIDs
        case .seriesList: request.listed = shownSeriesIDs
        case .shares: request.remoteShares = sharesRemote
        default: break
        }
        return request
    }

    /// The period the Analytics page shows, from where it keeps it.
    private var analyticsInterval: DateInterval {
        let defaults = UserDefaults.standard
        let preset = defaults.string(forKey: "analyticsPreset").flatMap(PeriodChoice.Preset.init(rawValue:)) ?? .last30Days
        let start = defaults.object(forKey: "analyticsStart") as? Double ?? Date().addingTimeInterval(-13 * 86_400).timeIntervalSince1970
        let end = defaults.object(forKey: "analyticsEnd") as? Double ?? Date().timeIntervalSince1970
        let choice = PeriodChoice(preset: preset, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        return choice.range.interval(earliest: meetings.map(\.start).min())
    }

    /// The Meetings list's rows as they show: the search and the filter applied, by day, newest first.
    private var shownMeetingIDs: [String] {
        let visible = MeetingListRows.visible(meetings, found: meetingMatches, kept: meetingFilter.matches)
        return MeetingGroups.byDay(MeetingListRows.listed(visible, liveID: nowCall?.id)).flatMap { $0.records.map(\.id) }
    }

    /// The Recurring list's rows as they show: the search and the filter applied, by weekday. A series on two days
    /// is one row, at its first place.
    private var shownSeriesIDs: [String] {
        let visible = seriesFilter.visible(series.all)
        let now = Date()
        let entries = visible.map { SeriesWeek.Entry($0, seconds: seriesFilter.lengths[$0.id], now: now) }
        var seen = Set<String>()
        let ordered = SeriesWeek.days(entries).flatMap(\.ids) + visible.map(\.id)
        return ordered.filter { seen.insert($0).inserted }
    }

    /// Makes the export, asks where to save it, and writes it. Nothing shows on success. One export at a time: the
    /// items wait while `exporting` is set.
    func export(_ offer: ExportOffer) {
        guard !exporting else { return }
        exporting = true
        let request = exportRequest(offer)
        Task {
            defer { exporting = false }
            guard let result = await makeExport(request) else {
                Log.info("Export: \(offer.kind.rawValue) has nothing to export")
                return exportAlert("There is nothing to export.", reason: "This page has nothing to put in the file now.")
            }
            let panel = NSSavePanel()
            let type: UTType = offer.kind.format == .pdf ? .pdf : .commaSeparatedText
            panel.allowedContentTypes = [type]
            panel.nameFieldStringValue = result.name + "." + (type.preferredFilenameExtension ?? offer.kind.format.rawValue)
            panel.canCreateDirectories = true
            let response = if let window = mainWindow, window.isVisible { await panel.beginSheetModal(for: window) } else { await panel.begin() }
            guard response == .OK, let url = panel.url else { return }
            do {
                try await writeExport(result, kind: offer.kind, to: url)
            } catch {
                let e = error as NSError
                Log.error("Export: \(offer.kind.rawValue) could not be written (\(e.domain) \(e.code))")
                exportAlert("Mossad could not save the file.", reason: error.localizedDescription)
            }
        }
    }

    /// The export as the app's chat reads the meetings: the same tools, and the app's own persona switch.
    func makeExport(_ request: ExportRequest) async -> ExportResult? {
        let records = meetings, owner = ownerName, paths = paths, personas = personasOn
        return await Task.detached(priority: .utility) {
            ChatTools(records: records, owner: owner, paths: paths, personaTraits: personas).export(request)
        }.value
    }

    /// Writes the file whole, and logs the kind, the format, and the count; never a name, a title, or a path.
    func writeExport(_ result: ExportResult, kind: ExportKind, to url: URL) async throws {
        let line = try await Task.detached(priority: .utility) { () -> String in
            let data = result.data(page: .standard())
            try data.write(to: url, options: .atomic)
            return switch result.content {
            case .document: "\(PDFComposer.pageCount(data)) pages"
            case .table: "\(result.count.rows ?? 0) rows"
            }
        }.value
        Log.info("Export: \(kind.rawValue) as \(kind.format.rawValue), \(line)")
    }

    private func exportAlert(_ title: String, reason: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = reason
        alert.alertStyle = .warning
        if let window = mainWindow, window.isVisible { alert.beginSheetModal(for: window) } else { _ = alert.runModal() }
    }
}
