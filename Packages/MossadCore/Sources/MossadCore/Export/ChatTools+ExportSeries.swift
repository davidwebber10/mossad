import Foundation

/// The Recurring exports, by the rules of the page and of `read_series`: `SeriesCatalog`, `SeriesReport`,
/// `SeriesSuggestion`, and `NextTimeBook`.
extension ChatTools {
    /// A series by its id or one of its keys only: an export names the series the window shows, never a guess.
    private func exportSeries(_ id: String, in all: [MeetingSeries]) -> MeetingSeries? {
        all.first { $0.id == id } ?? all.first { $0.keys.contains(id) }
    }

    /// What every report of one export reads from files, read once, as `recurring` does.
    private struct SeriesReads {
        var commitments: [Commitment]?
        var owner: OwnerIdentity
        var directory: PersonDirectory
    }

    private var seriesReads: SeriesReads {
        SeriesReads(commitments: paths.flatMap { CommitmentBook.peek(in: $0.commitments) }.map { exportShown($0.items) }, owner: ownerIdentity,
                    directory: fullDirectory)
    }

    private func seriesReport(_ s: MeetingSeries, _ reads: SeriesReads) -> SeriesReport {
        SeriesReport(series: s, records: records, commitments: reads.commitments, owner: reads.owner, directory: reads.directory,
                     ownerEmails: [settings.ownerEmail])
    }

    func exportSeriesReport(_ id: String) -> ExportResult? {
        let all = catalog(now: now).all
        guard let s = exportSeries(id, in: all) else { return nil }
        let reads = seriesReads
        let report = seriesReport(s, reads)

        var subtitle = [s.schedule.text() ?? (s.recurringInCalendar ? "Repeats in your calendar" : "Recurring")]
        if let next = s.next {
            subtitle.append("Next: " + next.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year().hour().minute()))
        }

        var tiles = [ExportTile("\(s.meetings.count)", "Meetings", note: report.since.map { "since \(shortDay($0))" })]
        if let m = report.medianMinutes {
            tiles.append(ExportTile("\(Int(m.rounded())) min", "Usual length", note: report.medianPlannedMinutes.map { "of \(Int($0.rounded())) planned" }))
        }
        if report.planned > 0 { tiles.append(ExportTile("\(report.ranOver) of \(report.planned)", "Runs over", note: "by 5 min or more")) }
        if let gaps = report.gaps { tiles.append(ExportTile("\(gaps)", "Not recorded", note: gaps == 1 ? "week with no meeting" : "times with no meeting")) }

        var blocks: [ExportBlock] = []
        if let line = report.line { blocks.append(.text(line, .lead)) }
        if !s.usualPeople.isEmpty { blocks.append(.tags(Array(s.usualPeople.prefix(12)))) }
        blocks += nextTimeBlocks(s, reads)
        blocks += historyBlocks(report)
        blocks += peopleBlocks(report)
        blocks += statsBlocks(s, report)
        blocks += openBlocks(report)

        let document = ExportDocument(eyebrow: "Recurring meeting", title: s.title, subtitle: subtitle, tiles: tiles, blocks: blocks,
                                      footer: exportFooter(s.title))
        return ExportResult(name: ExportFileName.make(s.title, suffix: "Series report"), content: .document(document))
    }

    // MARK: The tabs

    /// Next time: the owner's points, the coach's suggestions apart from them, and what was discussed.
    private func nextTimeBlocks(_ s: MeetingSeries, _ reads: SeriesReads) -> [ExportBlock] {
        let book = self.book ?? NextTimeBook()
        let points = book.points(of: s)
        let focus = profile.activeFocus
        let suggestions = SeriesSuggestion.make(for: s, records: records, commitments: reads.commitments, owner: reads.owner, points: points.open,
                                                answers: book.answers, goal: focus.map { (plan: $0.plan, oneOnOne: $0.goal?.measure == .oneOnOneTalkShare) },
                                                now: now)
        var blocks: [ExportBlock] = []
        if !points.open.isEmpty {
            blocks += [.subsection("Your points"), .list(points.open.map { p in
                let carried = p.carried?.count ?? 0
                return ExportItem(p.text, detail: carried > 0 ? "Carried over \(carried) \(carried == 1 ? "meeting" : "meetings")" : nil)
            }, .check)]
        }
        if !suggestions.isEmpty {
            blocks += [.subsection("Suggested"), .list(suggestions.map { ExportItem($0.text, detail: $0.kind.title, trailing: $0.source.label) }, .bullet)]
        }
        if !points.done.isEmpty {
            blocks += [.subsection("Discussed"), .list(points.done.prefix(10).map { p in
                ExportItem(p.text, detail: p.done?.quote.map { "\u{201C}\($0)\u{201D}" }, trailing: p.done.map { shortDay($0.date) }, done: true)
            }, .check)]
        }
        return blocks.isEmpty ? [] : [.section("Next time")] + blocks
    }

    private func historyBlocks(_ r: SeriesReport) -> [ExportBlock] {
        guard !r.rows.isEmpty else { return [] }
        let table = ExportTable(columns: [ExportColumn("Date", weight: 1.1), ExportColumn("Meeting", weight: 3), ExportColumn("Length", trailing: true),
                                          ExportColumn("Your share", trailing: true), ExportColumn("People", trailing: true)],
                                rows: r.rows.map { row in
                                    [.date(row.start), .text(row.headline ?? row.title), .text("\(Int(row.minutes.rounded())) min"),
                                     row.ownerShare.map { .text(Self.percent($0)) } ?? .empty, row.people.map { .number(Double($0), decimals: 0) } ?? .empty]
                                })
        return [.section("History"), .table(table)]
    }

    private func peopleBlocks(_ r: SeriesReport) -> [ExportBlock] {
        guard !r.attendees.isEmpty else { return [] }
        let bars = r.attendees.map { a -> ExportBar in
            let trend = switch a.trend {
            case .joined: " · Joined recently"
            case .droppedOff: " · Dropped off"
            case .steady: ""
            }
            return ExportBar(a.name + trend, value: "\(a.came) of \(a.of)", fraction: a.of > 0 ? Double(a.came) / Double(a.of) : 0)
        }
        var blocks: [ExportBlock] = [.section("People"), .subsection("Who comes"), .bars(bars)]
        // Each person's usual part of the talk, as the tab's "Talks" column; a share that is not known is left out.
        let talks = r.attendees.compactMap { a in a.share.map { ExportBar(a.name, value: Self.percent($0), fraction: $0) } }
        if !talks.isEmpty { blocks += [.subsection("Their part of the talk"), .bars(talks)] }
        if let who = r.talksMost {
            blocks += [.subsection("Talks most"), .text(who == "You" ? "You talk most in this series" + (r.ownerShare.map { ", \(Self.percent($0)) of the time." } ?? ".")
                                                         : "\(who) talks most in this series.", .body)]
        }
        return blocks
    }

    private func statsBlocks(_ s: MeetingSeries, _ r: SeriesReport) -> [ExportBlock] {
        guard !r.rows.isEmpty else { return [] }
        var facts: [ExportFact] = []
        if let m = r.medianMinutes {
            var line = "Usually \(Int(m.rounded())) min"
            if let p = r.medianPlannedMinutes { line += " of \(Int(p.rounded())) planned" }
            if let over = r.usualOverrun { line += over >= 2 ? ", \(Int(over.rounded())) min over." : over <= -2 ? ", \(Int(-over.rounded())) min early." : ", on time." } else { line += "." }
            facts.append(ExportFact("Length", line))
        }
        if let share = r.ownerShare {
            facts.append(ExportFact("Talk balance", "You usually talk \(Self.percent(share)) of the time"
                                    + (r.talksMost.map { $0 == "You" ? ", the most of anyone." : "; \($0) talks most." } ?? ".")))
        }
        let decisions = Double(r.rows.map(\.decisions.count).reduce(0, +)) / Double(r.rows.count)
        let items = Double(r.rows.map(\.actionItems.count).reduce(0, +)) / Double(r.rows.count)
        facts.append(ExportFact("Outcomes", String(format: "%.1f decisions and %.1f action items per meeting.", decisions, items)))
        if r.planned > 0 {
            facts.append(ExportFact("Start", "Started 5 min or more late \(r.startedLate) of \(r.planned) times; ran 5 min or more over \(r.ranOver) of \(r.planned) times."))
        }
        if let gaps = r.gaps, let line = s.schedule.skippedText(gaps: gaps) { facts.append(ExportFact("Skipped", Self.withoutAppName(line))) }
        return [.section("Stats"), .facts(facts)]
    }

    /// The page's "Skipped" line names the app; a PDF never does, as it may be handed to someone. Only the words
    /// that name it change.
    private static func withoutAppName(_ line: String) -> String {
        line.replacingOccurrences(of: "Mossad recorded every meeting", with: "Every meeting was recorded")
            .replacingOccurrences(of: "Mossad cannot tell a cancelled meeting from one it did not record.",
                                  with: "A cancelled meeting and one that was not recorded look the same.")
    }

    private func openBlocks(_ r: SeriesReport) -> [ExportBlock] {
        let groups: [(String, SeriesReport.OpenItem.Kind)] = [("Your tasks", .yourTask), ("Action items", .actionItem), ("Decisions that may be open", .pendingDecision)]
        var blocks: [ExportBlock] = []
        for (title, kind) in groups {
            let items = r.openItems.filter { $0.kind == kind }
            guard !items.isEmpty else { continue }
            blocks += [.subsection(title), .list(items.map { i in
                ExportItem(i.text, detail: [i.owner, shortDay(i.date)].compactMap { $0 }.joined(separator: " · "))
            }, .check)]
        }
        return blocks.isEmpty ? [] : [.section("Open items")] + blocks
    }

    // MARK: The CSVs

    func exportSeriesHistory(_ id: String) -> ExportResult? {
        guard let s = exportSeries(id, in: catalog(now: now).all) else { return nil }
        let report = seriesReport(s, seriesReads)
        func number(_ v: Double?, _ decimals: Int = 0) -> ExportCell { v.map { .number($0, decimals: decimals) } ?? .empty }
        let columns = ["Start", "Title", "Headline", "Minutes", "Planned minutes", "Minutes late", "Minutes over", "Your talk share %", "People",
                       "Decisions", "Action items", "Source"].map { ExportColumn($0) }
        let rows: [[ExportCell]] = report.rows.map { r in
            [.dateTime(r.start), .text(r.title), r.headline.map { .text($0) } ?? .empty, number(r.minutes.rounded()), number(r.plannedMinutes?.rounded()),
             number(r.lateMinutes?.rounded()), number(r.overMinutes?.rounded()), number(r.ownerShare.map { ($0 * 1000).rounded() / 10 }, 1),
             number(r.people.map(Double.init)), .number(Double(r.decisions.count), decimals: 0), .number(Double(r.actionItems.count), decimals: 0),
             .text(r.notesOnly ? "Gemini notes" : "Recording")]
        }
        return ExportResult(name: ExportFileName.make(s.title, suffix: "History"), content: .table(ExportTable(columns: columns, rows: rows)))
    }

    /// The list as it shows: the ids in their order; nil is every series, the next one first, as `recurring` lists them.
    func exportSeriesList(_ ids: [String]?) -> ExportResult? {
        let all = catalog(now: now).all
        let list: [MeetingSeries]
        if let ids {
            list = ids.compactMap { exportSeries($0, in: all) }
        } else {
            list = all.sorted { a, b in
                switch (a.next?.start, b.next?.start) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return (a.last?.start ?? .distantPast) > (b.last?.start ?? .distantPast)
                }
            }
        }
        guard !list.isEmpty else { return nil }
        // A book that does not read is not known: its cells are empty, never 0.
        let book = self.book, reads = seriesReads
        let columns = ["Title", "When", "Next", "Last", "Meetings", "Usual people", "Open points", "In one line"].map { ExportColumn($0) }
        let rows: [[ExportCell]] = list.map { s in
            [.text(s.title), .text(s.schedule.text() ?? "No fixed day"), s.next.map { .dateTime($0.start) } ?? .empty,
             s.last.map { .date($0.start) } ?? .empty, .number(Double(s.meetings.count), decimals: 0),
             s.usualPeople.isEmpty ? .empty : .text(s.usualPeople.joined(separator: ", ")),
             book.map { .number(Double($0.points(of: s).open.count), decimals: 0) } ?? .empty, seriesReport(s, reads).line.map { .text($0) } ?? .empty]
        }
        return ExportResult(name: ExportFileName.make("Recurring meetings " + Self.seriesListDay(now)),
                            content: .table(ExportTable(columns: columns, rows: rows)))
    }

    /// "2026-12-17", in the Mac's time zone, for a file name.
    private static func seriesListDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
