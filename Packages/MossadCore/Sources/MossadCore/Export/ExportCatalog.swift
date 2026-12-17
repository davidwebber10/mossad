import Foundation

public enum ExportFormat: String, Sendable { case pdf, csv }

public enum ExportKind: String, CaseIterable, Sendable {
    case personProfile, personMeetings, people
    case meeting, meetingWithTranscript, meetingAnalytics, meetingTranscript, meetingActionItems, meetingList, prep
    case seriesReport, seriesHistory, seriesList
    case analyticsReport, analyticsMeetings
    case tasks, tasksTable, bookmarks, bookmarksTable, shares
    case coachWeekly, coachGoals, chat

    public var format: ExportFormat {
        switch self {
        case .personProfile, .meeting, .meetingWithTranscript, .meetingAnalytics, .prep, .seriesReport,
             .analyticsReport, .tasks, .bookmarks, .coachWeekly, .coachGoals, .chat: .pdf
        case .personMeetings, .people, .meetingTranscript, .meetingActionItems, .meetingList, .seriesHistory,
             .seriesList, .analyticsMeetings, .tasksTable, .bookmarksTable, .shares: .csv
        }
    }
}

public struct ExportOffer: Equatable, Sendable, Identifiable {
    public var kind: ExportKind
    public var item: String?
    /// "Profile as PDF…", as the menu shows it.
    public var title: String

    public init(kind: ExportKind, item: String? = nil, title: String) {
        self.kind = kind
        self.item = item
        self.title = title
    }

    public var id: String { kind.rawValue }
    /// "Export Profile as PDF…", as the File menu shows it.
    public var commandTitle: String { "Export " + title }
}

/// What the window's place does not hold.
public struct ExportFacts: Equatable, Sendable {
    /// `transcript`: the meeting has lines, so its transcript CSV has rows (a notes-only meeting may have none).
    public enum Meeting: Equatable, Sendable { case written(actionItems: Bool, transcript: Bool = true), upcoming }
    /// The item open in Meetings; nil for none, recording, in work, or failed.
    public var meeting: Meeting?
    /// The person open in People.
    public var personFirstName: String?
    public var seriesOpen = false, chatOpen = false
    public var hasMeetings = false, hasPeople = false, hasSeries = false, hasTasks = false, hasBookmarks = false,
               hasShares = false, hasWeekly = false, hasGoals = false

    public init() {}
}

/// The offers of a place in the main window, in the order of the menu.
public enum ExportCatalog {
    /// Section names are `AppController.Section` raw values; Coach's pages are `CoachPage` raw values.
    public static func offers(place: NavigationPlace, facts: ExportFacts) -> [ExportOffer] {
        let item = place.item
        var kinds: [(ExportKind, String?)] = []
        switch place.section {
        case "People":
            if let item { kinds += [(.personProfile, item), (.personMeetings, item)] }
            if facts.hasPeople { kinds.append((.people, nil)) }
        case "Meetings":
            if let item, let meeting = facts.meeting {
                switch meeting {
                case .written(let actionItems, let transcript):
                    kinds += [(.meeting, item), (.meetingWithTranscript, item), (.meetingAnalytics, item)]
                    if transcript { kinds.append((.meetingTranscript, item)) }
                    if actionItems { kinds.append((.meetingActionItems, item)) }
                case .upcoming:
                    kinds.append((.prep, item))
                }
            }
            if facts.hasMeetings { kinds.append((.meetingList, nil)) }
        case "Recurring":
            if let item, facts.seriesOpen { kinds += [(.seriesReport, item), (.seriesHistory, item)] }
            if facts.hasSeries { kinds.append((.seriesList, nil)) }
        case "Analytics":
            if facts.hasMeetings { kinds += [(.analyticsReport, nil), (.analyticsMeetings, nil)] }
        case "Tasks":
            if facts.hasTasks { kinds += [(.tasks, nil), (.tasksTable, nil)] }
        case "Bookmarks":
            if facts.hasBookmarks { kinds += [(.bookmarks, nil), (.bookmarksTable, nil)] }
        case "Shares":
            if facts.hasShares { kinds.append((.shares, nil)) }
        case "Coach":
            if place.page == "weekly", facts.hasWeekly { kinds.append((.coachWeekly, nil)) }
            if place.page == "goals", facts.hasGoals { kinds.append((.coachGoals, nil)) }
        case "Chat":
            if let item, facts.chatOpen { kinds.append((.chat, item)) }
        default:
            break
        }
        return kinds.map { ExportOffer(kind: $0.0, item: $0.1, title: title($0.0, firstName: facts.personFirstName)) }
    }

    static func title(_ kind: ExportKind, firstName: String?) -> String {
        switch kind {
        case .personProfile: "Profile as PDF…"
        case .personMeetings: "Meetings with \(firstName ?? "this person") as CSV…"
        case .people: "All people as CSV…"
        case .meeting: "Meeting as PDF…"
        case .meetingWithTranscript: "Meeting with transcript as PDF…"
        case .meetingAnalytics: "Meeting analytics as PDF…"
        case .meetingTranscript: "Transcript as CSV…"
        case .meetingActionItems: "Action items as CSV…"
        case .meetingList: "Meeting list as CSV…"
        case .prep: "Before this meeting as PDF…"
        case .seriesReport: "Series report as PDF…"
        case .seriesHistory: "Series history as CSV…"
        case .seriesList: "Recurring meetings as CSV…"
        case .analyticsReport: "Analytics report as PDF…"
        case .analyticsMeetings: "Meetings in this period as CSV…"
        case .tasks: "Tasks as PDF…"
        case .tasksTable: "Tasks as CSV…"
        case .bookmarks: "Bookmarks as PDF…"
        case .bookmarksTable: "Bookmarks as CSV…"
        case .shares: "Shares as CSV…"
        case .coachWeekly: "Weekly review as PDF…"
        case .coachGoals: "Goals as PDF…"
        case .chat: "Chat as PDF…"
        }
    }
}
