import Foundation

/// The rules of a person's small talk, pure: one fact for a subject, the lines that show, and the "Ask about" prompts.
public enum SmallTalkRules {
    public static let shownLimit = 6
    public static let askLimit = 2
    /// A fact is fresh when it was said in the last 45 days, or when its day is from 7 days ago to 60 days ahead.
    public static let freshDays = 45.0
    public static let dayPastDays = 7
    public static let dayAheadDays = 60
    /// "Transcribe again" can move a line's start a little.
    static let markSeconds = 2.0

    /// Words that say when or how, not what: two facts that share them are not one subject.
    static let stopWords: Set<String> = [
        "about", "after", "again", "also", "away", "back", "been", "before", "being", "come", "comes", "coming", "days", "does", "doing", "done",
        "each", "every", "from", "gets", "getting", "goes", "going", "gone", "have", "having", "here", "into", "just", "last", "later", "like",
        "likes", "made", "make", "makes", "many", "more", "most", "much", "next", "only", "onto", "over", "plan", "plans", "planned", "planning",
        "really", "some", "soon", "spent", "spend", "spends", "still", "take", "takes", "taking", "took", "than", "that", "their", "them", "then",
        "there", "these", "they", "this", "those", "time", "times", "today", "tomorrow", "tonight", "upon", "very", "want", "wants", "week",
        "weeks", "weekend", "weekends", "went", "were", "what", "when", "where", "which", "while", "will", "with", "would", "year", "years",
        "month", "months", "yesterday", "morning", "evening", "night", "summer", "winter", "spring", "autumn", "fall", "holiday", "holidays",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]

    /// The words that say what a fact is about: four letters or more, no stop word, and never the first word, which
    /// is the person's own name.
    static func contentWords(_ text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return Set(words.dropFirst().filter { $0.count >= 4 && !stopWords.contains($0) })
    }

    /// The same subject: one person, one kind, and two content words in common.
    static func sameSubject(_ a: SmallTalkFact, _ b: SmallTalkFact) -> Bool {
        a.person == b.person && a.kind == b.kind && contentWords(a.text).intersection(contentWords(b.text)).count >= 2
    }

    /// The line of a deleted fact: the same words in that call, or a line that starts at the same moment.
    static func isMarked(_ pointer: PersonaPointer, by marks: [PersonaPointer]) -> Bool {
        marks.contains { $0.callID == pointer.callID && ($0.line == pointer.line || abs($0.at - pointer.at) <= markSeconds) }
    }

    /// The facts after new ones come in: a line the owner deleted never comes back, the same line twice is one fact
    /// (the newer reading), and a newer fact of a subject replaces the older one. An older fact never replaces a newer.
    public static func merge(existing: [SmallTalkFact], new: [SmallTalkFact], deleted: [PersonaPointer]) -> [SmallTalkFact] {
        var out = existing.filter { !isMarked($0.pointer, by: deleted) }
        for var fact in new.sorted(by: { ($0.date, $0.pointer.at) < ($1.date, $1.pointer.at) }) where !isMarked(fact.pointer, by: deleted) {
            if let i = out.firstIndex(where: { $0.person == fact.person && $0.pointer == fact.pointer }) {
                // The owner made a point of this line: its new reading does not ask again.
                fact.asked = fact.asked ?? out[i].asked
                out[i] = fact
                continue
            }
            let same = out.indices.filter { sameSubject(out[$0], fact) }
            if same.contains(where: { (out[$0].date, out[$0].pointer.at) > (fact.date, fact.pointer.at) }) { continue }
            for i in same.reversed() { out.remove(at: i) }
            out.append(fact)
        }
        return newestFirst(out)
    }

    static func newestFirst(_ facts: [SmallTalkFact]) -> [SmallTalkFact] {
        facts.sorted { ($0.date, $0.pointer.at, $0.id) > ($1.date, $1.pointer.at, $1.id) }
    }

    /// The lines the page shows: six at most, newest first.
    public static func shown(_ facts: [SmallTalkFact], limit: Int = shownLimit) -> [SmallTalkFact] {
        Array(newestFirst(facts).prefix(limit))
    }

    /// At most two prompts under "Next time I see", from the fresh facts that have a phrase to ask about and that the
    /// owner made no point of yet: a day still to come first (the nearest first), then the newest said. A fact whose
    /// day is more than 7 days past is never one.
    public static func askAbout(_ facts: [SmallTalkFact], now: Date, calendar: Calendar) -> [SmallTalkFact] {
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: -dayPastDays, to: today),
              let to = calendar.date(byAdding: .day, value: dayAheadDays, to: today) else { return [] }
        let fresh = facts.filter { f in
            guard f.ask?.nonBlank != nil, f.asked == nil else { return false }
            if let day = f.day.map({ calendar.startOfDay(for: $0) }) {
                if day < from { return false }
                if day <= to { return true }
            }
            return now.timeIntervalSince(f.date) <= freshDays * 86_400
        }
        func coming(_ f: SmallTalkFact) -> Date? { f.day.map { calendar.startOfDay(for: $0) }.flatMap { $0 >= today ? $0 : nil } }
        let ahead = fresh.filter { coming($0) != nil }.sorted { (coming($0) ?? today, $0.id) < (coming($1) ?? today, $1.id) }
        return Array((ahead + newestFirst(fresh.filter { coming($0) == nil })).prefix(askLimit))
    }

    /// The text of the point that a click adds for the person: "Ask about the trip to Italy". Nil with no phrase:
    /// such a fact is never an ask-about.
    public static func askWords(_ fact: SmallTalkFact) -> String? {
        fact.ask?.nonBlank.map { "Ask about " + $0 }
    }

    /// The facts that still have their proof: the meeting is there, and the line is still that person's, with the
    /// same words. A fact of a meeting that is gone, of a voice named again as someone else, or of a line that
    /// "Transcribe again" changed does not show; the next read of the call puts it right.
    public static func standing(_ facts: [SmallTalkFact], records: [String: CallRecord], saved: CoachPeople) -> [SmallTalkFact] {
        facts.filter { f in
            guard let r = records[f.callID] else { return false }
            return f.pointer.utterance(in: r, person: saved.canonical(f.person), saved: saved) != nil
        }
    }
}
