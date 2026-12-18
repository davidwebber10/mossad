import Foundation

/// The words the person page says about its marks: what VoiceOver reads for a dial, the week bars, a phrase, and a
/// pair, the label that opens a point's proof, and the small formats. Pure: the caller gives the clock.
public enum PersonPageWords {
    // MARK: A dial

    /// "Answer first to path first. Sam leans to answer first. You lean to path first."
    public static func dial(_ dial: PersonaDial, first: String) -> String {
        let left = lower(dial.left), right = lower(dial.right)
        var parts = ["\(dial.left) to \(right)."]
        if dial.person == nil {
            parts.append("Not known yet for \(first).")
        } else if let side = dial.leans {
            parts.append("\(first) leans to \(side == .left ? left : right).")
        } else {
            parts.append("\(first) is in the middle.")
        }
        if let owner = dial.owner {
            let side: PersonaDial.Side? = abs(owner - 0.5) < 1e-6 ? nil : (owner < 0.5 ? .left : .right)
            parts.append(side.map { "You lean to \($0 == .left ? left : right)." } ?? "You are in the middle.")
        }
        if let help = dial.help?.nonBlank { parts.append(help.hasSuffix(".") ? help : help + ".") }
        return parts.joined(separator: " ")
    }

    private static func lower(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    // MARK: The week bars

    /// "The last 26 weeks: 27 meetings, in 25 of the weeks. In rhythm, 6 weeks in a row."
    public static func weeks(_ pulse: PersonPulse) -> String {
        let total = pulse.weeks.reduce(0, +), with = pulse.weeks.filter { $0 > 0 }.count
        var text = "The last \(pulse.weeks.count) weeks: "
        text += total == 0 ? "no meetings." : "\(total) \(total == 1 ? "meeting" : "meetings"), in \(with) of the weeks."
        if let state = pulse.stateWords?.nonBlank { text += " " + state.replacingOccurrences(of: " · ", with: ", ") + "." }
        return text
    }

    /// Each week's bar as its part of the busiest week, 0 to 1. A week with no meeting is 0: a thin line, no bar.
    public static func barHeights(_ weeks: [Int]) -> [Double] {
        let most = weeks.max() ?? 0
        return weeks.map { most > 0 ? Double(max(0, $0)) / Double(most) : 0 }
    }

    // MARK: A phrase

    /// "net-net, said 41 times"
    public static func phrase(_ phrase: SignaturePhrase) -> String {
        "\(phrase.text), said \(phrase.count) \(phrase.count == 1 ? "time" : "times")"
    }

    /// The Meetings search for a phrase of a person: the person first, then the phrase as words to find. A phrase
    /// never starts a filter of its own.
    public static func phraseQuery(name: String, phrase: String) -> String {
        let people = name.split(whereSeparator: \.isWhitespace).map { "@" + $0 }
        let words = phrase.split(whereSeparator: \.isWhitespace).map { String($0.drop { $0 == "#" || $0 == "@" }) }.filter { !$0.isEmpty }
        return (people + words).joined(separator: " ")
    }

    // MARK: The proof of a point

    /// What opens the moments of a point: "Seen in 6 of 30 calls", or "3 moments" where the read has no count.
    /// Nil with no count and no line left to show.
    public static func proofLabel(_ detail: PersonPageData.PointDetail?) -> String? {
        guard let detail else { return nil }
        if let count = detail.count?.nonBlank { return "Seen " + count }
        guard !detail.proofs.isEmpty else { return nil }
        return "\(detail.proofs.count) \(detail.proofs.count == 1 ? "moment" : "moments")"
    }

    // MARK: Days and times

    /// "Dec 3", with the year in another year.
    public static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle()
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        return calendar.isDate(date, equalTo: now, toGranularity: .year) ? date.formatted(style.month(.abbreviated).day())
            : date.formatted(style.month(.abbreviated).day().year())
    }

    /// "01:12", and "1:02:05" from an hour on: a second of a recording.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// "Dec 3 · 01:12": the day of a call and the moment in it.
    public static func moment(day: Date, at: TimeInterval, now: Date, calendar: Calendar) -> String {
        "\(self.day(day, now: now, calendar: calendar)) · \(clock(at))"
    }

    /// "From 30 calls · updated Dec 3" under the read's headline.
    public static func readSource(_ brief: PersonBrief, now: Date, calendar: Calendar) -> String {
        let when = calendar.isDate(brief.updated, inSameDayAs: now) ? "today" : day(brief.updated, now: now, calendar: calendar)
        guard brief.calls > 0 else { return "Updated \(when)" }
        return "From \(brief.calls) \(brief.calls == 1 ? "call" : "calls") · updated \(when)"
    }

    // MARK: Small things

    /// The SF Symbol of a kind of small talk.
    public static func symbol(_ kind: SmallTalkFact.Kind) -> String {
        switch kind {
        case .trip: "airplane"
        case .familyEvent: "person.2"
        case .home: "house"
        case .hobby: "figure.run"
        case .food: "fork.knife"
        case .milestone: "flag"
        case .pet: "pawprint"
        case .other: "bubble.left"
        }
    }

    /// "From 14 calls." Nil when the count is not known.
    public static func fromCalls(_ calls: Int?) -> String? {
        guard let calls, calls > 0 else { return nil }
        return "From \(calls) \(calls == 1 ? "call" : "calls")."
    }

    /// A tile of "You and <first>": "4 · 11" over "cut-ins: you · Sam, per hour".
    public static func tile(_ two: PersonPageData.Two, what: String, unit: String, first: String) -> (value: String, label: String, spoken: String) {
        let you = PersonPageData.Talk.number(two.you), them = PersonPageData.Talk.number(two.them)
        return ("\(you) · \(them)", "\(what): you · \(first), \(unit)", "\(what) \(unit): you \(you), \(first) \(them)")
    }

    /// A row of "You and <first>" as one sentence for VoiceOver.
    public static func pair(_ pair: PersonaPair) -> String {
        "\(pair.kind == .differs ? "You differ." : "You match.") \(pair.text) \(pair.tip)"
    }
}
