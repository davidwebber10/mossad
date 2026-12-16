import XCTest
@testable import MossadCore

final class LiveMeetingChangeTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 2_000_000)

    private func event(_ title: String, code: String, from start: TimeInterval) -> CalendarEventInfo {
        CalendarEventInfo(title: title, start: at.addingTimeInterval(start), end: at.addingTimeInterval(start + 1800), attendees: [],
                          text: "https://meet.google.com/\(code)", isAllDay: false)
    }

    private func change(_ current: LiveMeetingChange? = nil, link: String?, sure: Bool = true, after seconds: TimeInterval = 1800,
                        events: [CalendarEventInfo] = [], noRecord: NoRecordBook = NoRecordBook()) -> LiveMeetingChange? {
        LiveMeetingChange.after(current, link: link, platform: .meet, sure: sure, at: at, callLink: "abc-defg-hij",
                                callStart: at.addingTimeInterval(-seconds), events: events, noRecord: noRecord)
    }

    func testASureChangeNamesTheNextMeetingFromItsInvite() {
        let next = change(link: "klm-nopq-rst", events: [event("First", code: "abc-defg-hij", from: -1800), event("Weekly check-in", code: "klm-nopq-rst", from: 0)])
        XCTAssertEqual(next, LiveMeetingChange(since: at, title: "Weekly check-in"))
    }

    /// Only an event that holds the link names it: the event of that time may be the first call's.
    func testWithNoInviteItHasNoName() {
        XCTAssertEqual(change(link: "klm-nopq-rst", events: [event("First", code: "abc-defg-hij", from: -60)]), LiveMeetingChange(since: at, title: nil))
    }

    func testAChangeThatIsNotSureSaysNothing() {
        XCTAssertNil(change(link: "klm-nopq-rst", sure: false))
        XCTAssertNil(change(link: nil, sure: false))
        let shown = LiveMeetingChange(since: at, title: "Weekly check-in")
        XCTAssertEqual(change(shown, link: nil, sure: false), shown)
    }

    func testBackInTheFirstMeetingTheLineGoes() {
        XCTAssertNil(change(LiveMeetingChange(since: at, title: nil), link: "abc-defg-hij"))
    }

    /// A wrong link, left after some seconds: no cut is made there (`CutPlan`), so the line must not promise one.
    func testAChangeNearTheStartSaysNothing() {
        XCTAssertNil(change(link: "klm-nopq-rst", after: 40))
        XCTAssertNotNil(change(link: "klm-nopq-rst", after: 60))
    }

    /// A mark never asks the do-not-record gate, so the owner must be told.
    func testAMeetingThatIsNotToBeRecordedSaysSo() throws {
        let private1 = event("Private 1:1", code: "klm-nopq-rst", from: 0)
        var book = NoRecordBook()
        book.set(.skipSeries, for: try XCTUnwrap(UpcomingMeeting.from([private1], now: at.addingTimeInterval(-600)).first))
        let next = try XCTUnwrap(change(link: "klm-nopq-rst", events: [private1], noRecord: book))
        XCTAssertTrue(next.isExcluded)
        XCTAssertEqual(next.line(time: "11:30 AM"), "Now in “Private 1:1”, since 11:30 AM. You chose not to record it, but this recording goes on. Press Stop to end it.")
    }

    func testTheWords() {
        XCTAssertEqual(LiveMeetingChange(since: at, title: "Weekly check-in").line(time: "11:30 AM"),
                       "Now in “Weekly check-in”, since 11:30 AM. No need to stop: Mossad splits the two after the call.")
        XCTAssertEqual(LiveMeetingChange(since: at, title: nil).line(time: "11:30 AM"),
                       "Now in another meeting, since 11:30 AM. No need to stop: Mossad splits the two after the call.")
    }
}
