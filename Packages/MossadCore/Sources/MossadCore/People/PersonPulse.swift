import Foundation

/// The rhythm of the meetings with one person, for the person page's Pulse and the band's week bars. Pure: the
/// caller gives the starts, `now`, and the Mac's calendar, whose own first weekday starts each week.
public struct PersonPulse: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Whole rhythm periods back from now that each had a meeting, 3 or more.
        case inRhythm(periods: Int)
        /// Whole weeks since the last meeting.
        case quiet(weeks: Int)
        case none
    }

    /// The longest time between two meetings of the last 12 months.
    public struct Gap: Equatable, Sendable {
        public var days: Int
        public var weeks: Int
        public var from: Date
        public var to: Date
        /// The first day of the month the gap's middle is in.
        public var month: Date
    }

    public static let weekCount = 26
    static let minimumMeetings = 4
    static let quietWeeks = 3.0
    static let rowMinimum = 3

    /// The meetings of each week, oldest first; the last is the week that holds `now`.
    public var weeks: [Int]
    public var weekStarts: [Date]
    public var state: State
    /// "In rhythm · 6 weeks in a row" or "Quiet for 6 weeks · usually each 2 weeks".
    public var stateWords: String?
    /// "Each 2 weeks"; nil with fewer than 4 meetings in the last 12 months.
    public var rhythm: String?
    public var longestGap: Gap?
    public var firstMet: Date?

    /// The starts the Pulse counts, by the band's rule (`PersonMeetings`: spoke, or invited on a sure match),
    /// without a meeting the owner missed.
    public static func starts(_ meetings: PersonMeetings) -> [Date] {
        meetings.rows.filter { !NextTimeRules.ownerMissed(notesOnly: $0.notesOnly, ownerPresent: $0.ownerPresent) }.map(\.start)
    }

    public static func make(starts: [Date], now: Date, calendar: Calendar) -> PersonPulse {
        let past = starts.filter { $0 <= now }.sorted()
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let weekStarts = (0..<weekCount).map { calendar.date(byAdding: .weekOfYear, value: $0 - (weekCount - 1), to: thisWeek) ?? thisWeek }
        let weeks = weekStarts.indices.map { i in
            let end = i + 1 < weekStarts.count ? weekStarts[i + 1] : (calendar.date(byAdding: .weekOfYear, value: 1, to: thisWeek) ?? now)
            return past.filter { $0 >= weekStarts[i] && $0 < end }.count
        }

        let yearAgo = calendar.date(byAdding: .month, value: -12, to: now) ?? now.addingTimeInterval(-365 * 86_400)
        // Two meetings on one day are one step of the rhythm.
        var days: [Date] = []
        for start in past.filter({ $0 >= yearAgo }) where days.last.map({ !calendar.isDate($0, inSameDayAs: start) }) ?? true {
            days.append(start)
        }
        let gaps = zip(days, days.dropFirst()).map { (from: $0, to: $1, days: $1.timeIntervalSince($0) / 86_400) }

        var pulse = PersonPulse(weeks: weeks, weekStarts: weekStarts, state: .none, firstMet: past.first)
        if let longest = gaps.max(by: { $0.days < $1.days }) {
            let middle = longest.from.addingTimeInterval(longest.to.timeIntervalSince(longest.from) / 2)
            pulse.longestGap = Gap(days: Int(longest.days.rounded()), weeks: Int((longest.days / 7).rounded()), from: longest.from, to: longest.to,
                                   month: calendar.dateInterval(of: .month, for: middle)?.start ?? middle)
        }
        guard days.count >= minimumMeetings, let last = past.last else { return pulse }
        let sorted = gaps.map(\.days).sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let period = Period(medianDays: median)
        pulse.rhythm = period.words

        let since = now.timeIntervalSince(last) / 86_400
        if since > 2 * median, since >= quietWeeks * 7 {
            let quiet = Int(since / 7)
            pulse.state = .quiet(weeks: quiet)
            pulse.stateWords = "Quiet for \(quiet) \(quiet == 1 ? "week" : "weeks") · usually \(period.words.lowercased())"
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

        /// "6 weeks", "3 months": the time that `count` periods cover.
        func span(_ count: Int) -> String {
            weeks > 0 ? "\(count * weeks) weeks" : "\(count * months) \(count * months == 1 ? "month" : "months")"
        }

        /// The whole periods back from now that each had a meeting. The period that holds now counts when it has one
        /// already, and is passed over when it does not: it is not over yet.
        func inARow(_ starts: [Date], now: Date, calendar: Calendar) -> Int {
            let unit: Calendar.Component = weeks > 0 ? .weekOfYear : .month
            let size = weeks > 0 ? weeks : months
            guard let current = calendar.dateInterval(of: unit, for: now) else { return 0 }
            // The block that holds now ends with the current week or month.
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
