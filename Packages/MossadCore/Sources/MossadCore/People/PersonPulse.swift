import Foundation

/// The rhythm of the meetings with one person, for the person page's Pulse and the band's week bars. Pure: the
/// caller gives the starts, `now`, and the Mac's calendar, whose own first weekday starts each week.
public struct PersonPulse: Codable, Equatable, Sendable {
    public enum State: Codable, Equatable, Sendable {
        /// Whole rhythm periods back from now that each had a meeting, 3 or more.
        case inRhythm(periods: Int)
        /// Whole weeks since the last meeting.
        case quiet(weeks: Int)
        case none
    }

    /// The longest time between two meetings of the last 12 months.
    public struct Gap: Codable, Equatable, Sendable {
        /// Days of the calendar from the one meeting's day to the next one's.
        public var days: Int
        /// The start of each of the two days.
        public var from: Date
        public var to: Date
        /// The first day of the month that the gap's middle is in.
        public var month: Date

        public init(days: Int, from: Date, to: Date, month: Date) {
            self.days = days
            self.from = from
            self.to = to
            self.month = month
        }

        /// Whole weeks.
        public var weeks: Int { days / 7 }

        /// "6 weeks"; under two weeks "9 days".
        public var words: String {
            days < 14 ? "\(days) \(days == 1 ? "day" : "days")" : "\(weeks) weeks"
        }
    }

    public static let weekCount = 26
    static let minimumMeetings = 4
    static let quietDays = 21
    static let rowMinimum = 3

    /// The meetings of each week, oldest first; the last is the week that holds `now`.
    public var weeks: [Int]
    public var weekStarts: [Date]
    public var state: State
    /// "In rhythm · 6 weeks in a row" or "Quiet for 6 weeks · usually each 2 weeks".
    public var stateWords: String?
    /// "Each 2 weeks"; nil with meetings on fewer than 4 days in the last 12 months.
    public var rhythm: String?
    public var longestGap: Gap?
    /// The first of the starts; from `make(_:now:calendar:)`, the first meeting that proves the two met.
    public var firstMet: Date?

    /// The starts the Pulse counts, by the band's rule (`PersonMeetings`: spoke, or invited on a sure match),
    /// without a meeting the owner missed.
    public static func starts(_ meetings: PersonMeetings) -> [Date] {
        meetings.rows.filter { !NextTimeRules.ownerMissed(notesOnly: $0.notesOnly, ownerPresent: $0.ownerPresent) }.map(\.start)
    }

    /// The band's proof that the two met (`PersonMeetings.Together.met`): they spoke, with the owner there.
    static func provesMet(_ row: PersonMeetings.Row) -> Bool { row.part == .spoke && row.ownerPresent == true }

    /// The Pulse of the person page. An invite is a bar of its week, and never the day the two first met.
    public static func make(_ meetings: PersonMeetings, now: Date, calendar: Calendar) -> PersonPulse {
        var pulse = make(starts: starts(meetings), now: now, calendar: calendar)
        pulse.firstMet = meetings.rows.filter { provesMet($0) && $0.start <= now }.map(\.start).min()
        return pulse
    }

    public static func make(starts: [Date], now: Date, calendar: Calendar) -> PersonPulse {
        let past = starts.filter { $0 <= now }.sorted()
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let weekStarts = (0..<weekCount).map { calendar.date(byAdding: .weekOfYear, value: $0 - (weekCount - 1), to: thisWeek) ?? thisWeek }
        let weeks = weekStarts.indices.map { i in
            let end = i + 1 < weekStarts.count ? weekStarts[i + 1] : (calendar.date(byAdding: .weekOfYear, value: 1, to: thisWeek) ?? now)
            return past.filter { $0 >= weekStarts[i] && $0 < end }.count
        }
        var pulse = PersonPulse(weeks: weeks, weekStarts: weekStarts, state: .none, firstMet: past.first)

        // Whole days of the calendar, so a clock change or another hour of the day never moves a gap.
        func daysBetween(_ a: Date, _ b: Date) -> Int {
            calendar.dateComponents([.day], from: a, to: b).day ?? Int((b.timeIntervalSince(a) / 86_400).rounded())
        }
        let yearAgo = calendar.date(byAdding: .month, value: -12, to: now) ?? now.addingTimeInterval(-365 * 86_400)
        // Two meetings on one day are one step of the rhythm.
        var days: [Date] = []
        for start in past where start >= yearAgo {
            let day = calendar.startOfDay(for: start)
            if days.last != day { days.append(day) }
        }
        let gaps = zip(days, days.dropFirst()).map { (from: $0, to: $1, days: daysBetween($0, $1)) }
        if let longest = gaps.max(by: { $0.days < $1.days }) {
            let middle = longest.from.addingTimeInterval(longest.to.timeIntervalSince(longest.from) / 2)
            pulse.longestGap = Gap(days: longest.days, from: longest.from, to: longest.to, month: calendar.dateInterval(of: .month, for: middle)?.start ?? middle)
        }
        guard days.count >= minimumMeetings, let last = days.last else { return pulse }
        let sorted = gaps.map { Double($0.days) }.sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let period = Period(medianDays: median)
        pulse.rhythm = period.words

        let since = daysBetween(last, calendar.startOfDay(for: now))
        if Double(since) > 2 * median, since >= quietDays {
            let quiet = since / 7
            pulse.state = .quiet(weeks: quiet)
            pulse.stateWords = "Quiet for \(quiet) weeks · usually \(period.words.lowercased())"
            return pulse
        }
        let row = period.inARow(past, now: now, calendar: calendar)
        if row >= rowMinimum {
            pulse.state = .inRhythm(periods: row)
            pulse.stateWords = "In rhythm · \(period.span(row)) in a row"
        }
        return pulse
    }

    /// The usual rhythm as a calendar period: a number of weeks or of months.
    struct Period {
        var weeks = 0
        var months = 0
        var severalAWeek = false

        init(medianDays d: Double) {
            switch d {
            case ..<4: weeks = 1; severalAWeek = true
            case ..<10.5: weeks = 1
            case ..<17.5: weeks = 2
            case ..<24.5: weeks = 3
            case ..<45: months = 1
            default: months = max(2, Int((d / 30.44).rounded()))
            }
        }

        var words: String {
            if severalAWeek { return "Several a week" }
            if weeks == 1 { return "Each week" }
            if weeks > 1 { return "Each \(weeks) weeks" }
            return months == 1 ? "Each month" : "Each \(months) months"
        }

        /// "6 weeks", "3 months": the time that `count` periods in a row cover.
        func span(_ count: Int) -> String {
            weeks > 0 ? "\(count * weeks) weeks" : "\(count * months) months"
        }

        /// The whole periods back from now that each had a meeting, in weeks or months of the calendar, as the
        /// bars show them. The period that holds now counts when it has one already, and is passed over when it
        /// does not: it is not over yet.
        func inARow(_ starts: [Date], now: Date, calendar: Calendar) -> Int {
            let unit: Calendar.Component = weeks > 0 ? .weekOfYear : .month
            let size = weeks > 0 ? weeks : months
            guard let current = calendar.dateInterval(of: unit, for: now) else { return 0 }
            var end = current.end
            var count = 0
            for index in 0..<240 {
                guard let start = calendar.date(byAdding: unit, value: -size, to: end) else { break }
                let has = starts.contains { $0 >= start && $0 < end }
                if has { count += 1 } else if index > 0 { break }
                end = start
            }
            return count
        }
    }
}
