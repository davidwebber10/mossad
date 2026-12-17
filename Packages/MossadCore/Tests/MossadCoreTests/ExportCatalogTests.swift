import XCTest
@testable import MossadCore

final class ExportCatalogTests: XCTestCase {
    private func offers(_ section: String, page: String? = nil, item: String? = nil,
                        _ fill: (inout ExportFacts) -> Void = { _ in }) -> [ExportOffer] {
        var facts = ExportFacts()
        fill(&facts)
        return ExportCatalog.offers(place: NavigationPlace(section: section, page: page, item: item), facts: facts)
    }

    private func titles(_ offers: [ExportOffer]) -> [String] { offers.map(\.title) }

    func testAPersonOpen() {
        let shown = offers("People", item: "p-1") { $0.personFirstName = "Sam"; $0.hasPeople = true }
        XCTAssertEqual(shown.map(\.kind), [.personProfile, .personMeetings, .people])
        XCTAssertEqual(titles(shown), ["Profile as PDF…", "Meetings with Sam as CSV…", "All people as CSV…"])
        XCTAssertEqual(shown[0].item, "p-1")
        XCTAssertEqual(shown[1].item, "p-1")
        XCTAssertNil(shown[2].item)
        XCTAssertEqual(shown[0].commandTitle, "Export Profile as PDF…")
    }

    func testPeopleWithNobodyOpen() {
        XCTAssertEqual(titles(offers("People") { $0.hasPeople = true }), ["All people as CSV…"])
        XCTAssertEqual(offers("People"), [])
    }

    func testAWrittenMeetingOpen() {
        let shown = offers("Meetings", item: "call-1") { $0.meeting = .written(actionItems: true); $0.hasMeetings = true }
        XCTAssertEqual(shown.map(\.kind), [.meeting, .meetingWithTranscript, .meetingAnalytics, .meetingTranscript,
                                          .meetingActionItems, .meetingList])
        XCTAssertEqual(titles(shown), ["Meeting as PDF…", "Meeting with transcript as PDF…", "Meeting analytics as PDF…",
                                       "Transcript as CSV…", "Action items as CSV…", "Meeting list as CSV…"])
        XCTAssertEqual(shown.dropLast().map(\.item), Array(repeating: "call-1", count: 5))
        XCTAssertNil(shown.last?.item)
    }

    func testAWrittenMeetingWithNoActionItems() {
        let shown = offers("Meetings", item: "call-1") { $0.meeting = .written(actionItems: false); $0.hasMeetings = true }
        XCTAssertFalse(shown.map(\.kind).contains(.meetingActionItems))
        XCTAssertEqual(shown.count, 5)
    }

    func testAMeetingWithNoTranscriptHasNoTranscriptCSV() {
        let shown = offers("Meetings", item: "call-1") { $0.meeting = .written(actionItems: false, transcript: false); $0.hasMeetings = true }
        XCTAssertEqual(shown.map(\.kind), [.meeting, .meetingWithTranscript, .meetingAnalytics, .meetingList])
    }

    func testAMeetingOpenFullPaneInCalendarMode() {
        let shown = offers("Meetings", page: "calendar", item: "call-1") { $0.meeting = .written(actionItems: false); $0.hasMeetings = true }
        XCTAssertEqual(shown.first?.kind, .meeting)
    }

    func testAnInviteOpen() {
        let shown = offers("Meetings", item: "up-1") { $0.meeting = .upcoming; $0.hasMeetings = true }
        XCTAssertEqual(shown.map(\.kind), [.prep, .meetingList])
        XCTAssertEqual(titles(shown), ["Before this meeting as PDF…", "Meeting list as CSV…"])
        XCTAssertEqual(shown[0].item, "up-1")
    }

    func testARecordingMeetingHasOnlyTheList() {
        let shown = offers("Meetings", item: "call-live") { $0.meeting = nil; $0.hasMeetings = true }
        XCTAssertEqual(titles(shown), ["Meeting list as CSV…"])
    }

    func testASeriesOpen() {
        let shown = offers("Recurring", item: "cal:abc") { $0.seriesOpen = true; $0.hasSeries = true }
        XCTAssertEqual(shown.map(\.kind), [.seriesReport, .seriesHistory, .seriesList])
        XCTAssertEqual(titles(shown), ["Series report as PDF…", "Series history as CSV…", "Recurring meetings as CSV…"])
        XCTAssertEqual(shown[0].item, "cal:abc")
    }

    func testRecurringWithNoSeriesOpen() {
        XCTAssertEqual(titles(offers("Recurring") { $0.hasSeries = true }), ["Recurring meetings as CSV…"])
    }

    func testAnalytics() {
        let shown = offers("Analytics") { $0.hasMeetings = true }
        XCTAssertEqual(shown.map(\.kind), [.analyticsReport, .analyticsMeetings])
        XCTAssertEqual(titles(shown), ["Analytics report as PDF…", "Meetings in this period as CSV…"])
    }

    func testTasks() {
        XCTAssertEqual(titles(offers("Tasks") { $0.hasTasks = true }), ["Tasks as PDF…", "Tasks as CSV…"])
    }

    func testBookmarks() {
        XCTAssertEqual(titles(offers("Bookmarks") { $0.hasBookmarks = true }), ["Bookmarks as PDF…", "Bookmarks as CSV…"])
    }

    func testShares() {
        let shown = offers("Shares", item: "share-1") { $0.hasShares = true }
        XCTAssertEqual(titles(shown), ["Shares as CSV…"])
        XCTAssertNil(shown[0].item)
    }

    func testCoachWeeklyReview() {
        XCTAssertEqual(titles(offers("Coach", page: "weekly") { $0.hasWeekly = true; $0.hasGoals = true }), ["Weekly review as PDF…"])
    }

    func testCoachGoals() {
        XCTAssertEqual(titles(offers("Coach", page: "goals") { $0.hasWeekly = true; $0.hasGoals = true }), ["Goals as PDF…"])
    }

    func testAChatOpen() {
        let shown = offers("Chat", item: "chat-1") { $0.chatOpen = true }
        XCTAssertEqual(titles(shown), ["Chat as PDF…"])
        XCTAssertEqual(shown[0].item, "chat-1")
        XCTAssertEqual(offers("Chat"), [])
    }

    func testPlacesWithNoExport() {
        let all: (inout ExportFacts) -> Void = {
            $0.hasMeetings = true; $0.hasPeople = true; $0.hasSeries = true; $0.hasTasks = true; $0.hasBookmarks = true
            $0.hasShares = true; $0.hasWeekly = true; $0.hasGoals = true
        }
        XCTAssertEqual(offers("Settings", page: "general", all), [])
        XCTAssertEqual(offers("Log", all), [])
        XCTAssertEqual(offers("Screens", all), [])
        XCTAssertEqual(offers("Coach", page: "findings", all), [])
        XCTAssertEqual(offers("Coach", page: "knowledge", all), [])
        XCTAssertEqual(offers("Coach", page: "settings", all), [])
    }

    func testAnEmptyListHasNone() {
        XCTAssertEqual(offers("Tasks"), [])
        XCTAssertEqual(offers("Bookmarks"), [])
        XCTAssertEqual(offers("Shares"), [])
        XCTAssertEqual(offers("Analytics"), [])
        XCTAssertEqual(offers("Meetings"), [])
        XCTAssertEqual(offers("Coach", page: "weekly"), [])
        XCTAssertEqual(offers("Coach", page: "goals"), [])
    }

    func testEachKindHasItsFormat() {
        XCTAssertEqual(ExportKind.personProfile.format, .pdf)
        XCTAssertEqual(ExportKind.personMeetings.format, .csv)
        XCTAssertEqual(ExportKind.tasks.format, .pdf)
        XCTAssertEqual(ExportKind.tasksTable.format, .csv)
        XCTAssertEqual(ExportKind.bookmarksTable.format, .csv)
        XCTAssertEqual(ExportKind.shares.format, .csv)
        XCTAssertEqual(ExportKind.chat.format, .pdf)
        for kind in ExportKind.allCases {
            XCTAssertEqual(kind.format == .pdf, ExportCatalog.title(kind, firstName: nil).hasSuffix("PDF…"), "\(kind)")
        }
    }
}
