import Foundation

public struct ExportRequest: Sendable {
    public var kind: ExportKind
    /// A person id or name, a call id, an upcoming invite's id, a series id, or a chat id.
    public var item: String?
    /// The Analytics page's period.
    public var period: DateInterval?
    /// The ids of a list as it shows, in its order; nil is the whole list.
    public var listed: [String]?
    /// The shares as the server listed them for the Shares page; nil when the page has no answer.
    public var remoteShares: [ServerShare]?
    /// What the person page adds to the profile PDF: the archetype, the Pulse, the read, the style, and the rest.
    public var personExtras: PersonExportExtras

    public init(kind: ExportKind, item: String? = nil, period: DateInterval? = nil, listed: [String]? = nil, remoteShares: [ServerShare]? = nil,
                personExtras: PersonExportExtras = PersonExportExtras()) {
        self.kind = kind
        self.item = item
        self.period = period
        self.listed = listed
        self.remoteShares = remoteShares
        self.personExtras = personExtras
    }
}

public struct ExportResult: Equatable, Sendable {
    public enum Content: Equatable, Sendable { case document(ExportDocument), table(ExportTable) }
    /// The file name with no extension, already clean.
    public var name: String
    public var content: Content

    public init(name: String, content: Content) {
        self.name = name
        self.content = content
    }

    /// The file's bytes: the PDF or the CSV.
    public func data(page: ExportPage = .standard()) -> Data {
        switch content {
        case .document(let document): PDFComposer.data(document, page: page)
        case .table(let table): CSVWriter.data(table)
        }
    }

    /// Rows of a table, for the log line. A PDF's pages are known only once it is made: `PDFComposer.pageCount`.
    public var count: (pages: Int?, rows: Int?) {
        switch content {
        case .document: (nil, nil)
        case .table(let table): (nil, table.rows.count)
        }
    }
}

extension ChatTools {
    /// nil when the item is gone or the export has nothing to show.
    public func export(_ request: ExportRequest) -> ExportResult? {
        let item = request.item
        switch request.kind {
        case .personProfile: return item.flatMap { exportPersonProfile($0, extras: request.personExtras) }
        case .personMeetings: return item.flatMap(exportPersonMeetings)
        case .people: return exportPeople()
        case .meeting: return item.flatMap { exportMeeting($0, transcript: false) }
        case .meetingWithTranscript: return item.flatMap { exportMeeting($0, transcript: true) }
        case .meetingAnalytics: return item.flatMap(exportMeetingAnalytics)
        case .meetingTranscript: return item.flatMap(exportTranscript)
        case .meetingActionItems: return item.flatMap(exportActionItems)
        case .meetingList: return exportMeetingList(request.listed)
        case .prep: return item.flatMap(exportPrep)
        case .seriesReport: return item.flatMap(exportSeriesReport)
        case .seriesHistory: return item.flatMap(exportSeriesHistory)
        case .seriesList: return exportSeriesList(request.listed)
        case .analyticsReport: return exportAnalyticsReport(request.period)
        case .analyticsMeetings: return exportAnalyticsMeetings(request.period)
        case .tasks: return exportTasks(table: false)
        case .tasksTable: return exportTasks(table: true)
        case .bookmarks: return exportBookmarks(table: false)
        case .bookmarksTable: return exportBookmarks(table: true)
        case .shares: return exportShares(remote: request.remoteShares)
        case .coachWeekly: return exportWeekly()
        case .coachGoals: return exportGoals()
        case .chat: return item.flatMap(exportChat)
        }
    }

    /// "Sam Carter · Exported Dec 17, 2026", by `now`.
    func exportFooter(_ title: String) -> String {
        "\(title) · Exported \(shortDay(now))"
    }
}
