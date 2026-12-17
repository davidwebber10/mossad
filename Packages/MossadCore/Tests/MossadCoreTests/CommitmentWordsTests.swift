import XCTest
@testable import MossadCore

/// The words of a task as the Tasks page, a meeting, the prep page, and an export say them, and the tasks with no
/// date grouped by the person promised.
final class CommitmentWordsTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Thu, Dec 17, 2026 at noon UTC.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))! }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }

    private func task(_ to: String? = nil, meeting: String? = "Budget review", due: Int? = nil) -> Commitment {
        Commitment(text: "Send it", to: to, callID: meeting.map { _ in "c1" }, callTitle: meeting, madeAt: day(-5).addingTimeInterval(3600),
                   due: due.map(day), created: day(-4))
    }

    func testTheDueWords() {
        XCTAssertEqual(task(due: -3).dueWords(now: now, calendar: calendar), "3 days late")
        XCTAssertEqual(task(due: -1).dueWords(now: now, calendar: calendar), "1 day late")
        XCTAssertEqual(task(due: -3).lateDays(now: now, calendar: calendar), 3)
        XCTAssertEqual(task(due: 0).dueWords(now: now, calendar: calendar), "Today")
        XCTAssertEqual(task(due: 1).dueWords(now: now, calendar: calendar), "Tomorrow")
        XCTAssertEqual(task(due: 8).dueWords(now: now, calendar: calendar), "Fri, Dec 25")
        XCTAssertNil(task().dueWords(now: now, calendar: calendar), "no date, no words")
        var done = task(due: -3)
        done.done = now
        XCTAssertNil(done.dueWords(now: now, calendar: calendar), "a done task is not late")
        XCTAssertEqual(done.doneWords(calendar: calendar), "Done Dec 17")
        XCTAssertNil(task().doneWords(calendar: calendar))
    }

    func testTheSourceAndTheDetailWords() {
        XCTAssertEqual(task().sourceWords(calendar: calendar), "Budget review, Dec 12")
        XCTAssertEqual(task(meeting: nil).sourceWords(calendar: calendar), "Added Dec 13", "one added by hand says when")
        XCTAssertEqual(task("Sam Carter").detailWords(showPerson: true, showSource: true, calendar: calendar), "Sam Carter · Budget review, Dec 12")
        XCTAssertEqual(task("Sam Carter").detailWords(showPerson: false, showSource: true, calendar: calendar), "Budget review, Dec 12")
        XCTAssertEqual(task("Sam Carter").detailWords(showPerson: true, showSource: false, calendar: calendar), "Sam Carter")
        XCTAssertEqual(task().detailWords(showPerson: true, showSource: false, calendar: calendar), "")
    }

    func testTheTasksWithNoDateGoByPersonTheMostFirstAndNoOneNamedLast() {
        let list = [task(nil), task("Sam Carter"), task("Ana Ruiz"), task(" ana ruiz "), task("Sam Carter"), task("Kim Park"), task("")]
        let groups = CommitmentPersonGroup.make(list)
        XCTAssertEqual(groups.map(\.name), ["Ana Ruiz", "Sam Carter", "Kim Park", nil])
        XCTAssertEqual(groups.map(\.items.count), [2, 2, 1, 2])
        XCTAssertEqual(groups.map(\.id), ["Ana Ruiz", "Sam Carter", "Kim Park", ""])
    }
}
