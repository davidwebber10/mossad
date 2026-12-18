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

    /// The month labels under the bars that have room: a label less than `least` bars before the next one gives
    /// way to it (the last days of a month at the left edge), so two never run into each other.
    public static func axis(_ labels: [(index: Int, text: String)], least: Int = 2) -> [(index: Int, text: String)] {
        labels.enumerated().filter { i, label in
            i + 1 == labels.count || labels[i + 1].index - label.index >= least
        }.map(\.element)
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

    // MARK: In place of a read

    /// The one line a page shows where a person has no read yet, and whether it points to Settings > Coach. Under
    /// the bar: how far the person is. Over it: the first reads wait for the owner's yes, as the ledger says it
    /// (the line itself is then the button to Settings > Coach), or the coach reads, or, when the app knows that
    /// the reads wait in Settings, that none is written yet. Nil for a person with a read and where reads do not show.
    public static func readLine(_ page: PersonPageData, waitsInSettings: Bool) -> (text: String, settings: Bool, button: Bool)? {
        guard page.read == nil else { return nil }
        if let needs = page.readNeeds?.nonBlank { return (needs.hasSuffix(".") ? needs : needs + ".", false, false) }
        if let yes = page.readNeedsYes?.nonBlank { return (yes, true, true) }
        guard let coming = page.readComing?.nonBlank else { return nil }
        return waitsInSettings ? ("The coach has not written a read of \(page.first) yet.", true, false) : (coming, false, false)
    }
}

extension PersonPageData {
    /// Whether the page holds something that is covered while the owner shares the screen or records a call with
    /// the person: the coach's read in each of its forms, the small talk, and the signature phrases, which are the
    /// person's own words. The pulse and the numbers are never covered.
    public var hasCovered: Bool { coverLabel != nil }

    /// What the closed row names: the coach's read when the page has a part of the coach's, else the phrases alone.
    /// Nil when nothing of the page is covered.
    public var coverLabel: String? {
        if archetype != nil || read != nil || !dials.isEmpty || !pairs.isEmpty || !smallTalk.isEmpty || !askAbout.isEmpty { return "The coach’s read" }
        return phrases.isEmpty ? nil : "Signature phrases"
    }
}
