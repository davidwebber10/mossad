import XCTest
@testable import MossadCore

/// The person page's Pulse: 26 week bars, the usual rhythm, "in rhythm", "quiet", the longest gap, and first met.
final class PersonPulseTests: XCTestCase {
    private func calendar(firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = firstWeekday
        return c
    }

    private var monday: Calendar { calendar(firstWeekday: 2) }

    /// Wednesday 2026-12-16, 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_422_400)

    private func day(_ offset: Double, hour: Double = 0) -> Date { now.addingTimeInterval((offset * 24 + hour) * 3600) }

    func testNowIsAWednesday() {
        XCTAssertEqual(monday.component(.weekday, from: now), 4)
    }

    // MARK: The weeks

    func testTwentySixWeeksOldestFirstWithTheWeekOfNowLast() {
        let p = PersonPulse.make(starts: [day(-1), day(-2), day(-9), day(-200)], now: now, calendar: monday)
        XCTAssertEqual(p.weeks.count, 26)
        XCTAssertEqual(p.weekStarts.count, 26)
        XCTAssertEqual(p.weeks.last, 2, "Monday and Tuesday of this week")
        XCTAssertEqual(p.weeks[24], 1)
        XCTAssertEqual(p.weeks.reduce(0, +), 3, "a meeting before the 26 weeks is in no bar")
        XCTAssertEqual(monday.component(.weekday, from: p.weekStarts.last!), 2)
        XCTAssertEqual(p.weekStarts.last, monday.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        XCTAssertEqual(p.weekStarts.first, monday.date(byAdding: .weekOfYear, value: -25, to: p.weekStarts.last!))
    }

    func testAWeekStartsOnTheCalendarsOwnFirstDay() {
        let sunday = calendar(firstWeekday: 1)
        // Sunday 2026-12-13: in this week on a Sunday calendar, in the week before on a Monday calendar.
        let p = PersonPulse.make(starts: [day(-3)], now: now, calendar: sunday)
        XCTAssertEqual(sunday.component(.weekday, from: p.weekStarts.last!), 1)
        XCTAssertEqual(p.weeks.last, 1)
        let m = PersonPulse.make(starts: [day(-3)], now: now, calendar: monday)
        XCTAssertEqual(m.weeks.last, 0)
        XCTAssertEqual(m.weeks[24], 1)
    }

    func testAMeetingAfterNowCountsNowhere() {
        let p = PersonPulse.make(starts: [day(1)], now: now, calendar: monday)
        XCTAssertEqual(p.weeks.reduce(0, +), 0)
        XCTAssertNil(p.firstMet)
    }

    // MARK: The rhythm

    func testTheRhythmIsTheMedianGapOfTheLastYearInWords() {
        let cases: [(Double, String)] = [(2, "Several a week"), (7, "Each week"), (14, "Each 2 weeks"), (21, "Each 3 weeks"), (30, "Each month"),
                                         (61, "Each 2 months"), (91, "Each 3 months")]
        for (gap, words) in cases {
            let starts = (0..<4).map { day(-Double($0) * gap - 1) }
            XCTAssertEqual(PersonPulse.make(starts: starts, now: now, calendar: monday).rhythm, words, "gap \(gap)")
        }
    }

    func testNoRhythmWithFewerThanFourMeetingsInTheLastYear() {
        let p = PersonPulse.make(starts: [day(-1), day(-8), day(-15), day(-400), day(-407)], now: now, calendar: monday)
        XCTAssertNil(p.rhythm)
        XCTAssertEqual(p.state, PersonPulse.State.none)
        XCTAssertNil(p.stateWords)
    }

    func testTwoMeetingsOnOneDayAreOneForTheRhythm() {
        let p = PersonPulse.make(starts: [day(-1), day(-1, hour: 2), day(-1, hour: 4), day(-8)], now: now, calendar: monday)
        XCTAssertNil(p.rhythm, "two days of meetings are no rhythm")
    }

    // MARK: In rhythm

    func testWeeklyMeetingsInARowCountWholeWeeksBackFromNow() {
        // Each Monday for 6 weeks, this week's included.
        let starts = (0..<6).map { day(-2 - Double($0) * 7) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.state, .inRhythm(periods: 6))
        XCTAssertEqual(p.stateWords, "In rhythm · 6 weeks in a row")
    }

    func testThisWeekWithNoMeetingYetDoesNotBreakTheRow() {
        let starts = (1...5).map { day(-2 - Double($0) * 7) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.state, .inRhythm(periods: 5))
    }

    func testAMissedWeekEndsTheRow() {
        let starts = [day(-2), day(-9), day(-23), day(-30), day(-37), day(-44)]
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.rhythm, "Each week")
        XCTAssertEqual(p.state, PersonPulse.State.none, "2 weeks in a row is under 3")
    }

    func testARowOfTwoWeekPeriodsSaysItsWeeks() {
        let starts = (0..<4).map { day(-2 - Double($0) * 14) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.rhythm, "Each 2 weeks")
        XCTAssertEqual(p.state, .inRhythm(periods: 4))
        XCTAssertEqual(p.stateWords, "In rhythm · 8 weeks in a row")
    }

    func testAMonthlyRowSaysItsMonths() {
        let starts = (0..<4).map { monday.date(from: DateComponents(year: 2026, month: 12 - $0, day: 3))! }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.rhythm, "Each month")
        XCTAssertEqual(p.state, .inRhythm(periods: 4))
        XCTAssertEqual(p.stateWords, "In rhythm · 4 months in a row")
    }

    func testSeveralAWeekCountsWeeks() {
        let starts = (0..<12).map { day(-1 - Double($0) * 3) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.rhythm, "Several a week")
        XCTAssertEqual(p.stateWords, "In rhythm · 6 weeks in a row")
    }

    // MARK: Quiet

    func testQuietWhenTheTimeSinceTheLastMeetingIsOverTwiceTheUsualGap() {
        let starts = (0..<5).map { day(-43 - Double($0) * 14) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.state, .quiet(weeks: 6))
        XCTAssertEqual(p.stateWords, "Quiet for 6 weeks · usually each 2 weeks")
    }

    func testNotQuietUnderThreeWeeks() {
        let starts = (0..<6).map { day(-18 - Double($0) * 3) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.rhythm, "Several a week")
        XCTAssertEqual(p.state, PersonPulse.State.none)
    }

    func testNotQuietAtTwiceTheGapOrLess() {
        let starts = (0..<5).map { day(-28 - Double($0) * 14) }
        XCTAssertEqual(PersonPulse.make(starts: starts, now: now, calendar: monday).state, PersonPulse.State.none)
    }

    // MARK: The tiles

    func testTheLongestGapOfTheLastYearWithItsMonth() throws {
        // 2026-10-01 to 2026-11-12 is 6 weeks; its middle is in October.
        let dates = [(2026, 12, 10), (2026, 11, 26), (2026, 11, 12), (2026, 10, 1), (2026, 9, 17), (2025, 6, 1)]
        let starts = dates.map { monday.date(from: DateComponents(year: $0.0, month: $0.1, day: $0.2))! }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        let gap = try XCTUnwrap(p.longestGap)
        XCTAssertEqual(gap.days, 42)
        XCTAssertEqual(gap.weeks, 6)
        XCTAssertEqual(gap.month, monday.date(from: DateComponents(year: 2026, month: 10, day: 1)))
        XCTAssertEqual(p.firstMet, starts.last, "first met reads every meeting, not only the last year")
    }

    func testNoLongestGapWithOneMeetingInTheLastYear() {
        let p = PersonPulse.make(starts: [day(-3), day(-500)], now: now, calendar: monday)
        XCTAssertNil(p.longestGap)
        XCTAssertEqual(p.firstMet, day(-500))
    }

    func testNoMeetingsIsAllUnknown() {
        let p = PersonPulse.make(starts: [], now: now, calendar: monday)
        XCTAssertEqual(p.weeks, Array(repeating: 0, count: 26))
        XCTAssertNil(p.rhythm)
        XCTAssertNil(p.longestGap)
        XCTAssertNil(p.firstMet)
        XCTAssertEqual(p.state, PersonPulse.State.none)
    }

    func testAGapIsCountedInDaysOfTheCalendar() throws {
        // 23:00 on a Monday to 01:00 on the Wednesday after: 26 hours, and two days on the calendar.
        let a = monday.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 23))!
        let b = monday.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 1))!
        let gap = try XCTUnwrap(PersonPulse.make(starts: [a, b], now: now, calendar: monday).longestGap)
        XCTAssertEqual(gap.days, 2)
        XCTAssertEqual(gap.from, monday.date(from: DateComponents(year: 2026, month: 11, day: 2)))
        XCTAssertEqual(gap.to, monday.date(from: DateComponents(year: 2026, month: 11, day: 4)))
    }

    func testTheGapInWords() {
        func gap(_ days: Int) -> PersonPulse.Gap { PersonPulse.Gap(days: days, from: now, to: now, month: now) }
        XCTAssertEqual(gap(1).words, "1 day")
        XCTAssertEqual(gap(13).words, "13 days")
        XCTAssertEqual(gap(14).words, "2 weeks")
        XCTAssertEqual(gap(20).words, "2 weeks", "whole weeks, as the quiet state counts them")
        XCTAssertEqual(gap(42).words, "6 weeks")
        XCTAssertEqual(gap(42).weeks, 6)
    }

    func testQuietCountsDaysOfTheCalendar() {
        // Each Wednesday at 18:00; the last one three weeks ago today. It is noon: under 21 times 24 hours, and 21 days.
        let starts = (0..<5).map { day(-21 - Double($0) * 7, hour: 6) }
        let p = PersonPulse.make(starts: starts, now: now, calendar: monday)
        XCTAssertEqual(p.state, .quiet(weeks: 3))
        XCTAssertEqual(p.stateWords, "Quiet for 3 weeks · usually each week")
    }

    func testAWeekAcrossAClockChangeIsStillAWeek() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.firstWeekday = 2
        // Mondays at 09:00 local, over the change of 2026-11-01.
        let starts = (0..<6).map { c.date(from: DateComponents(year: 2026, month: 10, day: 12 + $0 * 7, hour: 9))! }
        let at = c.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        let p = PersonPulse.make(starts: starts, now: at, calendar: c)
        XCTAssertEqual(p.rhythm, "Each week")
        XCTAssertEqual(p.longestGap?.days, 7)
        XCTAssertEqual(p.state, .inRhythm(periods: 6))
        XCTAssertEqual(Array(p.weeks.suffix(6)), [1, 1, 1, 1, 1, 1])
    }

    // MARK: The starts

    func testTheStartsLeaveOutAMeetingTheOwnerMissed() {
        func row(_ id: String, _ start: Date, notesOnly: Bool, ownerPresent: Bool?, part: PersonMeetings.Row.Part = .spoke) -> PersonMeetings.Row {
            PersonMeetings.Row(id: id, title: "Weekly sync", start: start, seconds: 1800, platform: .zoom, notesOnly: notesOnly, part: part,
                               ownerPresent: ownerPresent, tags: [])
        }
        let meetings = PersonMeetings(rows: [
            row("a", day(-1), notesOnly: false, ownerPresent: true),
            row("b", day(-2), notesOnly: false, ownerPresent: true, part: .invited),
            row("c", day(-3), notesOnly: true, ownerPresent: nil),
            row("d", day(-4), notesOnly: true, ownerPresent: true),
        ])
        XCTAssertEqual(PersonPulse.starts(meetings), [day(-1), day(-2), day(-4)])
    }

    private func row(_ id: String, _ start: Date, notesOnly: Bool = false, ownerPresent: Bool? = true, part: PersonMeetings.Row.Part = .spoke) -> PersonMeetings.Row {
        PersonMeetings.Row(id: id, title: "Weekly sync", start: start, seconds: 1800, platform: .zoom, notesOnly: notesOnly, part: part,
                           ownerPresent: ownerPresent, tags: [])
    }

    func testFirstMetOfThePageIsTheFirstMeetingThatProvesIt() {
        // An invite does not prove that they came: it is a bar of its week, and not the day the two met.
        let meetings = PersonMeetings(rows: [row("a", day(-1)), row("b", day(-8)), row("c", day(-300), part: .invited),
                                             row("d", day(-400), notesOnly: true, ownerPresent: nil)])
        let p = PersonPulse.make(meetings, now: now, calendar: monday)
        XCTAssertEqual(p.firstMet, day(-8))
        XCTAssertEqual(p.weeks.suffix(2), [1, 1])
        XCTAssertEqual(PersonPulse.make(starts: PersonPulse.starts(meetings), now: now, calendar: monday).weeks, p.weeks)
        let invited = PersonMeetings(rows: [row("c", day(-300), part: .invited)])
        XCTAssertNil(PersonPulse.make(invited, now: now, calendar: monday).firstMet, "not known, never the invite's day")
    }

    func testTheProofOfAMeetingIsTheBandsOwn() {
        let rows = [row("a", day(-1)), row("b", day(-2), part: .invited), row("c", day(-3), notesOnly: true, ownerPresent: nil),
                    row("d", day(-4), notesOnly: true, ownerPresent: true), row("e", day(-5), notesOnly: true, ownerPresent: true, part: .invited)]
        XCTAssertEqual(rows.filter(PersonPulse.provesMet).count, PersonMeetings.together(rows, now: now).met)
        XCTAssertEqual(rows.filter(PersonPulse.provesMet).map(\.id), ["a", "d"])
    }
}
