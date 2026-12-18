import Foundation

/// A phrase a person says much more often than the other people of the owner's meetings.
public struct SignaturePhrase: Codable, Equatable, Sendable, Identifiable {
    /// As the person says it: lowercased, with an apostrophe kept ("what's the ask").
    public var text: String
    public var count: Int
    public var meetings: Int
    /// The person's rate (uses by words spoken) against the rate of the other speakers of the same meetings, at
    /// most 10: the number that orders the phrases.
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
/// one count of all records. Pure: no file, no clock, no model.
public enum SignaturePhrases {
    static let maxWords = 4
    static let minimumUses = 6
    static let minimumMeetings = 3
    static let minimumRatio = 4.0
    /// Past this the ratio no longer orders: a phrase that nobody says back is not above a habit that is said more.
    static let ratioCap = 10.0
    static let minimumTalk: TimeInterval = 20 * 60
    static let window: TimeInterval = 365 * 86_400
    static let shown = 6
    /// Two phrases are one saying when the one with fewer uses has at least this share of the other's.
    static let sameShare = 0.8
    /// A word of a habit is a word that at least this many other speakers say.
    static let ordinarySpeakers = 3

    /// The size of a phrase by its rank among the person's phrases: the first is 1, the next two 2, the rest 3.
    public static func weight(rank: Int) -> Int { rank <= 0 ? 1 : rank < 3 ? 2 : 3 }

    /// By person id (the canonical id of now), at most 6 for a person, by the ratio, then the count, then the text.
    /// `names` are words to leave out (people's and companies' names); every topic tag of the records is left out
    /// too. The owner and a person with "Keep a read" off have none: their lines count with the other speakers'.
    public static func compute(records: [CallRecord], saved: CoachPeople, owner: String, names: Set<String>, now: Date)
        -> [String: [SignaturePhrase]] {
        let since = now.addingTimeInterval(-window)
        let used = records.filter { $0.status == .written && $0.moveTo == nil && !$0.utterances.isEmpty && $0.start >= since }
        let others = saved.others
        let read = Set(others.map(\.id)).subtracting(saved.notProfiled)

        var text = SignatureText(names: nameWords(people: others.map(\.name) + [owner], names: names))
        var people: [String] = [], place: [String: Int] = [:]
        // Each speaker of all meetings once: the owner, each saved person, each other name, and every voice with no name as one.
        var voices: [String: Int] = [:], ownVoice: [Int] = []
        func voice(_ key: String) -> Int {
            if let known = voices[key] { return known }
            // 0 is the owner, and 1 is every voice with no name.
            let new = voices.count + 2
            voices[key] = new
            return new
        }
        var words: [Int] = [], talk: [TimeInterval] = []
        /// The words of the other speakers in the meetings where the person spoke.
        var nearWords: [Int] = []
        var allWords = 0
        for (index, r) in used.enumerated() {
            let mine = PersonaExtractor.ownerKeys(r, owner: owner)
            var whose: [String: (person: Int, voice: Int)] = [:]
            for key in Set(r.utterances.map(\.speakerKey)) {
                if mine.contains(key) {
                    whose[key] = (-1, 0)
                    continue
                }
                guard let id = person(of: key, in: r, saved: saved) else {
                    let name = (r.speakerNames[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    whose[key] = (-1, name.isEmpty || name.hasPrefix("speaker ") ? 1 : voice("name:\(name)"))
                    continue
                }
                var at = -1
                if read.contains(id) {
                    at = place[id] ?? people.count
                    if at == people.count {
                        place[id] = at
                        people.append(id)
                        words.append(0)
                        talk.append(0)
                        nearWords.append(0)
                        ownVoice.append(voice("person:\(id)"))
                    }
                }
                whose[key] = (at, voice("person:\(id)"))
            }
            let speakers = r.utterances.map { whose[$0.speakerKey]?.person ?? -1 }
            let spoken = text.add(r.utterances.map(\.text), people: speakers, voices: r.utterances.map { whose[$0.speakerKey]?.voice ?? 1 }, record: index)
            var here: [Int: Int] = [:]
            for (i, u) in r.utterances.enumerated() where speakers[i] >= 0 {
                here[speakers[i], default: 0] += spoken[i]
                talk[speakers[i]] += max(0, u.end - u.start)
            }
            let all = spoken.reduce(0, +)
            allWords += all
            for (p, own) in here {
                words[p] += own
                nearWords[p] += all - own
            }
        }
        text.finish()

        let counted = talk.map { $0 >= minimumTalk }
        let said = SignatureCount.tallies(of: text, counted: counted, maxWords: maxWords, uses: minimumUses, meetings: minimumMeetings)
        let totals = SignatureCount.totals(of: text, grams: Set(said.flatMap(\.keys)), maxWords: maxWords)
        let near = SignatureCount.near(of: text, said: said, maxWords: maxWords)
        let sayers = SignatureCount.Speakers(of: text)
        // A topic of an older meeting is still a topic.
        let topics = Topics(tags: records.flatMap(\.tags))

        var out: [String: [SignaturePhrase]] = [:]
        for (p, grams) in said.enumerated() where !grams.isEmpty {
            let spoke = Double(words[p]), rest = Double(allWords - words[p])
            guard spoke > 0, rest > 0 else { continue }
            var found: [Found] = []
            for (gram, tally) in grams {
                // Nobody else said it: against one use, so the ratio stays a number.
                let theirs = Double(max((totals[gram] ?? tally.count) - tally.count, 1))
                let ratio = (Double(tally.count) / spoke) / (theirs / rest)
                guard ratio >= minimumRatio else { continue }
                // Against the people of the same meetings: what they say back is the meeting's topic, not the person's
                // habit. This ratio orders. With nobody else in the person's meetings, the ratio against all others does.
                let echo = near[p][gram] ?? 0
                let same = nearWords[p] > 0 ? (Double(tally.count) / spoke) / (Double(max(echo, 1)) / Double(nearWords[p])) : ratio
                if echo > 0, same < minimumRatio { continue }
                let ids = gram.ids
                let parts = ids.map { text.words[Int($0)] }
                // A habit is made of ordinary words. A word that only a few people ever say is a word of the job.
                let rare = zip(ids, parts).contains { id, word in
                    !SignatureWords.common.contains(word) && sayers.others(saying: id, besides: ownVoice[p]) < ordinarySpeakers
                }
                found.append(Found(gram: gram, words: parts, count: tally.count, meetings: tally.meetings, ratio: min(same, ratioCap),
                                   leftOut: rare || topics.holdsTag(parts)))
            }
            let phrases = sayings(found, topics: topics.words).sorted { a, b in
                if a.ratio != b.ratio { return a.ratio > b.ratio }
                if a.count != b.count { return a.count > b.count }
                return a.text < b.text
            }
            if !phrases.isEmpty { out[people[p]] = Array(phrases.prefix(shown)) }
        }
        return out
    }

    // MARK: Whose line

    /// The rule of `PersonaPointer` and `PersonaExtractor.speakers`: the record's id that the saved people know,
    /// else the name that is surely one saved person. A first name alone is a guess.
    private static func person(of key: String, in r: CallRecord, saved: CoachPeople) -> String? {
        guard let id = PersonaPointer.person(of: key, in: r, saved: saved) else { return nil }
        let name = (r.speakerNames[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard r.speakerPeople?[key] != nil || name.split(whereSeparator: \.isWhitespace).count >= 2 else { return nil }
        return id
    }

    // MARK: Names and topics

    /// The words of the names of people and companies. A word that everybody says ("will", "may") is no name.
    static func nameWords(people: [String], names: Set<String>) -> Set<String> {
        var out: Set<String> = []
        for name in people + names {
            out.formUnion(SignatureText.plainWords(name).filter { $0.count > 1 && !SignatureWords.common.contains($0) })
        }
        return out
    }

    /// The topic tags of the meetings: each tag as a whole, and its words.
    private struct Topics {
        var tags: Set<String> = []
        var words: Set<String> = []

        init(tags all: [String]) {
            for tag in Set(all) {
                let parts = SignatureText.plainWords(tag).map(SignatureWords.fold)
                guard !parts.isEmpty else { continue }
                tags.insert(parts.joined(separator: " "))
                words.formUnion(parts.filter { !SignatureWords.common.contains($0) })
            }
        }

        func holdsTag(_ parts: [String]) -> Bool {
            let folded = parts.map(SignatureWords.fold)
            for i in folded.indices {
                for j in (i + 1)...folded.count where tags.contains(folded[i..<j].joined(separator: " ")) { return true }
            }
            return false
        }
    }

    // MARK: One saying, one phrase

    private struct Found {
        var gram: SignatureGram
        var words: [String]
        var count: Int
        var meetings: Int
        var ratio: Double
        /// It holds a topic tag or a word of the job, or it is said mostly inside a phrase that does.
        var leftOut: Bool
    }

    /// A saying shows once. Phrases are one saying when one is inside the other, or when they are the same length
    /// and one is the other moved by a word ("at the end of", "end of the day"), and the one with fewer uses has
    /// at least 80% of the other's. Of one saying the longest that reads as a phrase stays; a saying with no such
    /// phrase ("you know what i mean") shows nothing, so no piece of it stands in for it.
    private static func sayings(_ all: [Found], topics: Set<String>) -> [SignaturePhrase] {
        var found = all.sorted { $0.words.count > $1.words.count }
        let at = Dictionary(uniqueKeysWithValues: found.enumerated().map { ($1.gram, $0) })
        func inside(_ f: Found, _ body: (Int) -> Void) {
            let ids = f.gram.ids
            guard ids.count > 1 else { return }
            for n in 1..<ids.count {
                for start in 0...(ids.count - n) {
                    if let j = at[SignatureGram(ids[start..<(start + n)])], Double(f.count) >= sameShare * Double(found[j].count) { body(j) }
                }
            }
        }
        // The longest first, so a piece of a piece of a topic phrase goes too ("for the kiln schedule").
        for i in found.indices where found[i].leftOut { inside(found[i]) { found[$0].leftOut = true } }
        var group = Array(found.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while group[i] != i { i = group[i] }
            return i
        }
        func join(_ i: Int, _ j: Int) {
            let a = root(i), b = root(j)
            if a != b { group[max(a, b)] = min(a, b) }
        }
        func same(_ a: Found, _ b: Found) -> Bool { Double(min(a.count, b.count)) >= sameShare * Double(max(a.count, b.count)) }

        var byHead: [SignatureGram: [Int]] = [:]
        for (i, f) in found.enumerated() where f.words.count >= 3 { byHead[SignatureGram(f.gram.ids.dropLast()), default: []].append(i) }
        for (i, f) in found.enumerated() where f.words.count > 1 {
            inside(f) { join(i, $0) }
            for j in byHead[SignatureGram(f.gram.ids.dropFirst())] ?? [] where j != i && same(f, found[j]) { join(i, j) }
        }

        func ends(_ f: Found) -> Int {
            (SignatureWords.common.contains(f.words[0]) ? 0 : 1) + (SignatureWords.common.contains(f.words[f.words.count - 1]) ? 0 : 1)
        }
        var best: [Int: Found] = [:]
        for (i, f) in found.enumerated() where !f.leftOut && SignatureWords.isSaying(f.words, topics: topics) {
            let key = root(i)
            guard let b = best[key] else { best[key] = f; continue }
            let better: Bool
            if f.words.count != b.words.count { better = f.words.count > b.words.count }
            else if ends(f) != ends(b) { better = ends(f) > ends(b) }
            else if f.ratio != b.ratio { better = f.ratio > b.ratio }
            else if f.count != b.count { better = f.count > b.count }
            else { better = f.words.joined(separator: " ") < b.words.joined(separator: " ") }
            if better { best[key] = f }
        }
        return best.values.map { SignaturePhrase(text: $0.words.joined(separator: " "), count: $0.count, meetings: $0.meetings, ratio: $0.ratio) }
    }
}
