import Foundation

/// A phrase a person says much more often than the other people of the owner's meetings.
public struct SignaturePhrase: Equatable, Sendable, Identifiable {
    /// As the person says it: lowercased, with an apostrophe kept ("what's the ask").
    public var text: String
    public var count: Int
    public var meetings: Int
    /// The person's uses for each 1,000 words against the rate of all other speakers together.
    public var ratio: Double

    public var id: String { text }

    public init(text: String, count: Int, meetings: Int, ratio: Double) {
        self.text = text
        self.count = count
        self.meetings = meetings
        self.ratio = ratio
    }
}

/// Code only: the phrases of each person from their own lines in the written meetings of the last 12 months, in
/// one pass over all records. Pure: no file, no clock, no model.
public enum SignaturePhrases {
    static let maxWords = 4
    static let minimumUses = 6
    static let minimumMeetings = 3
    static let minimumRatio = 4.0
    static let minimumTalk: TimeInterval = 20 * 60
    static let window: TimeInterval = 365 * 86_400
    static let shown = 6
    /// A shorter phrase goes when a longer one that holds it counts with at least this share of its uses.
    static let keptShare = 0.8

    /// The size of a phrase by its rank among the person's phrases: the first is 1, the next two 2, the rest 3.
    public static func weight(rank: Int) -> Int { rank == 0 ? 1 : rank < 3 ? 2 : 3 }

    private struct Tally {
        var count = 0
        var meetings = 0
        var last = -1
    }

    /// By person id (the canonical id of now), at most 6 for a person, by the ratio and then the count. `names` are
    /// words to leave out (people's and companies' names); every topic tag of the records is left out too.
    public static func compute(records: [CallRecord], saved: CoachPeople, owner: String, names: Set<String>, now: Date)
        -> [String: [SignaturePhrase]] {
        let since = now.addingTimeInterval(-window)
        let used = records.filter { $0.status == .written && $0.moveTo == nil && !$0.utterances.isEmpty && $0.start >= since }

        var all: [String: Int] = [:]
        var mine: [String: [String: Tally]] = [:]
        var words: [String: Int] = [:]
        var talk: [String: TimeInterval] = [:]
        var allWords = 0

        for (index, r) in used.enumerated() {
            let ownerKeys = PersonaExtractor.ownerKeys(r, owner: owner)
            var whose: [String: String?] = [:]
            for u in r.utterances {
                let key = u.speakerKey
                if whose[key] == nil {
                    let id = ownerKeys.contains(key) ? nil : PersonaPointer.person(of: key, in: r, saved: saved)
                    whose[key] = .some(id.flatMap { saved.name(of: $0) != nil ? $0 : nil })
                }
                let person = whose[key] ?? nil
                let segments = segments(of: u.text)
                let count = segments.reduce(0) { $0 + $1.count }
                allWords += count
                if let person {
                    words[person, default: 0] += count
                    talk[person, default: 0] += max(0, u.end - u.start)
                }
                for seg in segments {
                    for i in seg.indices {
                        for n in 1...min(maxWords, seg.count - i) {
                            let phrase = seg[i..<(i + n)].joined(separator: " ")
                            all[phrase, default: 0] += 1
                            guard let person else { continue }
                            var t = mine[person]?[phrase] ?? Tally()
                            t.count += 1
                            if t.last != index { t.meetings += 1; t.last = index }
                            mine[person, default: [:]][phrase] = t
                        }
                    }
                }
            }
        }

        let left = leftOut(records: records, saved: saved, owner: owner, names: names)
        var out: [String: [SignaturePhrase]] = [:]
        for (person, tallies) in mine where (talk[person] ?? 0) >= minimumTalk {
            let spoke = Double(words[person] ?? 0), others = Double(allWords) - spoke
            guard spoke > 0, others > 0 else { continue }
            var counted: [String: SignaturePhrase] = [:]
            for (phrase, t) in tallies where t.count >= minimumUses && t.meetings >= minimumMeetings {
                let parts = phrase.split(separator: " ").map(String.init)
                guard isPhrase(parts, leftOut: left) else { continue }
                let theirs = Double(max((all[phrase] ?? 0) - t.count, 1))
                let ratio = (Double(t.count) / spoke) / (theirs / others)
                guard ratio >= minimumRatio else { continue }
                counted[phrase] = SignaturePhrase(text: phrase, count: t.count, meetings: t.meetings, ratio: ratio)
            }
            let kept = oneSaying(withoutInner(counted))
            let ordered = kept.sorted { a, b in
                if a.ratio != b.ratio { return a.ratio > b.ratio }
                if a.count != b.count { return a.count > b.count }
                return a.text < b.text
            }
            if !ordered.isEmpty { out[person] = Array(ordered.prefix(shown)) }
        }
        return out
    }

    // MARK: Words

    /// The runs of words of a line, split where punctuation stands, with each hidden-number label taken out, so a
    /// phrase never spans a sentence break or a label.
    static func segments(of text: String) -> [[String]] {
        var line = text.lowercased()
        for kind in SensitiveKind.allCases { line = line.replacingOccurrences(of: kind.label.lowercased(), with: " | ") }
        var out: [[String]] = [], seg: [String] = [], word = ""
        func endWord() {
            let w = word.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
            if !w.isEmpty { seg.append(w) }
            word = ""
        }
        func endSegment() {
            endWord()
            if !seg.isEmpty { out.append(seg) }
            seg = []
        }
        for c in line {
            if c.isLetter || c.isNumber { word.append(c) }
            else if c == "'" || c == "\u{2019}" || c == "\u{2018}" { word.append("'") }
            else if c == "-" && !word.isEmpty { word.append(c) }
            else if c.isWhitespace { endWord() }
            else { endSegment() }
        }
        endSegment()
        return out
    }

    private struct LeftOut {
        var words: Set<String>
        var phrases: Set<String>
    }

    /// The words of people's and companies' names (the first and last word of each saved person's name, the owner's
    /// too), and the topic tags as whole phrases.
    private static func leftOut(records: [CallRecord], saved: CoachPeople, owner: String, names: Set<String>) -> LeftOut {
        var words: Set<String> = []
        for name in saved.others.map(\.name) + [owner] {
            let parts = segments(of: name).flatMap { $0 }
            if let first = parts.first { words.insert(first) }
            if let last = parts.last { words.insert(last) }
        }
        for name in names { words.formUnion(segments(of: name).flatMap { $0 }.filter { !stopWords.contains($0) }) }
        var phrases: Set<String> = []
        for r in records { for tag in r.tags { for seg in segments(of: tag) { phrases.insert(seg.joined(separator: " ")) } } }
        return LeftOut(words: words, phrases: phrases)
    }

    private static func isPhrase(_ parts: [String], leftOut: LeftOut) -> Bool {
        if parts.count == 1, parts[0].count < 4 { return false }
        if parts.contains(where: { $0.contains(where: \.isNumber) }) { return false }
        if parts.contains(where: leftOut.words.contains) { return false }
        for i in parts.indices {
            for j in (i + 1)...parts.count where leftOut.phrases.contains(parts[i..<j].joined(separator: " ")) { return false }
        }
        guard parts.allSatisfy(stopWords.contains) else { return true }
        // Only common words: a saying of three words or more ("as it were"), never one with a filler in it.
        return parts.count >= 3 && !hasFiller(parts)
    }

    private static func hasFiller(_ parts: [String]) -> Bool {
        if parts.contains(where: fillerWords.contains) { return true }
        return zip(parts, parts.dropFirst()).contains { fillerPairs.contains("\($0) \($1)") }
    }

    // MARK: Overlaps

    /// A phrase inside a longer counted phrase that has at least 80% of its uses goes: the longer one says it.
    private static func withoutInner(_ counted: [String: SignaturePhrase]) -> [SignaturePhrase] {
        var inner: Set<String> = []
        for (text, longer) in counted {
            let parts = text.split(separator: " ")
            guard parts.count > 1 else { continue }
            for n in 1..<parts.count {
                for i in 0...(parts.count - n) {
                    let sub = parts[i..<(i + n)].joined(separator: " ")
                    if let shorter = counted[sub], Double(longer.count) >= keptShare * Double(shorter.count) { inner.insert(sub) }
                }
            }
        }
        return counted.values.filter { !inner.contains($0.text) }
    }

    /// Windows of one longer saying ("at the end of", "the end of the", "end of the day") are one phrase: of a chain
    /// of phrases of one length, each the one before moved by a word, with counts within 80% of each other, the one
    /// with the fewest common words at its ends stays.
    private static func oneSaying(_ phrases: [SignaturePhrase]) -> [SignaturePhrase] {
        let byText = Dictionary(phrases.map { ($0.text, $0) }, uniquingKeysWith: { a, _ in a })
        var seen: Set<String> = []
        var out: [SignaturePhrase] = []
        for p in phrases.sorted(by: { $0.text < $1.text }) where !seen.contains(p.text) {
            var group: [SignaturePhrase] = []
            var queue = [p]
            seen.insert(p.text)
            while let q = queue.popLast() {
                group.append(q)
                let parts = q.text.split(separator: " ").map(String.init)
                guard parts.count > 1 else { continue }
                let head = parts.dropLast().joined(separator: " "), tail = parts.dropFirst().joined(separator: " ")
                for other in phrases where !seen.contains(other.text) {
                    let o = other.text.split(separator: " ").map(String.init)
                    guard o.count == parts.count, o.dropFirst().joined(separator: " ") == head || o.dropLast().joined(separator: " ") == tail,
                          Double(min(q.count, other.count)) >= keptShare * Double(max(q.count, other.count)) else { continue }
                    seen.insert(other.text)
                    queue.append(byText[other.text]!)
                }
            }
            func ends(_ s: SignaturePhrase) -> Int {
                let parts = s.text.split(separator: " ").map(String.init)
                return (stopWords.contains(parts.first!) ? 0 : 1) + (stopWords.contains(parts.last!) ? 0 : 1)
            }
            out.append(group.max { a, b in
                if ends(a) != ends(b) { return ends(a) < ends(b) }
                if a.count != b.count { return a.count < b.count }
                return a.text > b.text
            }!)
        }
        return out
    }

    // MARK: Common words

    static let fillerWords: Set<String> = ["um", "uh", "uhm", "umm", "erm", "er", "ah", "hmm", "mm", "mhm", "yeah", "yep", "yup", "okay", "ok", "oh"]
    static let fillerPairs: Set<String> = ["you know", "i mean", "kind of", "sort of", "i guess", "i think"]

    static let stopWords: Set<String> = fillerWords.union([
        "a", "an", "the", "and", "or", "but", "if", "so", "as", "of", "at", "by", "for", "with", "about", "to", "from", "in", "on", "into",
        "over", "under", "up", "down", "out", "off", "then", "than", "too", "very", "just", "also", "only", "not", "no", "yes", "all",
        "any", "some", "more", "most", "much", "many", "other", "such", "own", "same", "each", "both", "few",
        "i", "me", "my", "mine", "we", "us", "our", "ours", "you", "your", "yours", "he", "him", "his", "she", "her", "hers", "it", "its",
        "they", "them", "their", "theirs", "this", "that", "these", "those", "there", "here", "what", "which", "who", "whom", "whose",
        "when", "where", "why", "how", "is", "am", "are", "was", "were", "be", "been", "being", "have", "has", "had", "having", "do",
        "does", "did", "doing", "done", "will", "would", "shall", "should", "can", "could", "may", "might", "must", "get", "got", "go",
        "going", "gonna", "wanna", "like", "well", "really", "right", "now", "know", "mean", "kind", "sort", "guess", "think", "thing",
        "things", "lot", "one", "say", "said", "see", "want", "let", "make",
        "i'm", "i've", "i'd", "i'll", "you're", "you've", "you'd", "you'll", "we're", "we've", "we'd", "we'll", "they're", "they've",
        "they'd", "they'll", "he's", "she's", "it's", "that's", "there's", "what's", "here's", "let's", "don't", "doesn't", "didn't",
        "isn't", "aren't", "wasn't", "weren't", "can't", "couldn't", "won't", "wouldn't", "shouldn't", "haven't", "hasn't", "hadn't"
    ])
}
