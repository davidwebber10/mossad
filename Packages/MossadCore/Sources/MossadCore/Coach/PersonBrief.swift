import CryptoKit
import Foundation

/// The coach's read on one person, across all of the owner's calls with them. For another person (style 3) it is how
/// the person thinks: a headline and up to five sections of insights, each with the moments it stands on
/// (`PersonReadWriter`). The owner's own read keeps the older form (`PersonBriefWriter`): how others can best work
/// with them.
public struct PersonBrief: Codable, Equatable, Sendable, Hashable {
    public struct Point: Codable, Equatable, Sendable, Hashable {
        public var text: String
        public var callID: String?
        /// The same for the same words, so "Not right" can name the point. Nil in a read from before style 3.
        public var id: String?
        /// The moments the point stands on, the clearest first.
        public var moments: [PersonaPointer]?
        /// "Try:", one sentence to say or do. Only on an advice point.
        public var say: String?
        /// The id of the insight an advice point rests on.
        public var restsOn: String?
        /// The calls that the cited moments are from, for "in 6 of 30 calls" with `PersonBrief.calls`.
        public var calls: Int?

        public init(text: String, callID: String?) {
            self.text = text
            self.callID = callID
        }

        public init(text: String, moments: [PersonaPointer], say: String? = nil, restsOn: String? = nil) {
            self.text = text
            callID = moments.first?.callID
            id = Self.id(of: text)
            self.moments = moments
            self.say = say
            self.restsOn = restsOn
        }

        enum CodingKeys: String, CodingKey { case text, callID, id, moments, say, restsOn, calls }

        /// A field in another shape is left out; the words stay.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text)
            callID = try? c.decodeIfPresent(String.self, forKey: .callID)
            id = try? c.decodeIfPresent(String.self, forKey: .id)
            moments = (try? c.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: .moments))?.values
            say = try? c.decodeIfPresent(String.self, forKey: .say)
            restsOn = try? c.decodeIfPresent(String.self, forKey: .restsOn)
            calls = try? c.decodeIfPresent(Int.self, forKey: .calls)
        }

        /// "r" and the first 10 hex characters of the SHA-256 of the words, lowercased and with single spaces.
        public static func id(of text: String) -> String {
            let plain = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "r" + SHA256.hash(data: Data(plain.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
        }
    }

    public struct Section: Codable, Equatable, Sendable, Hashable {
        public var title: String
        public var points: [Point]

        public init(title: String, points: [Point]) {
            self.title = title
            self.points = points
        }

        enum CodingKeys: String, CodingKey { case title, points }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            points = (try? c.decodeIfPresent(LossyArray<Point>.self, forKey: .points))?.values ?? []
        }
    }

    public var headline: String
    public var sections: [Section]
    /// The calls with them it was built from. In style 3: the read calls.
    public var calls: Int
    public var updated: Date
    /// The prompt's version. Nil in reads from style 1.
    public var style: Int?
    /// The moments the headline stands on, in style 3.
    public var headlineMoments: [PersonaPointer]?

    /// 3: how the person thinks, each point a pattern with its moments. Only for a person who is not the owner.
    public static let currentStyle = 3
    /// The owner's own read: general ways to engage them, short. A read of the owner in an older style is written
    /// again at once.
    public static let ownerStyle = 2

    public init(headline: String, sections: [Section], calls: Int, updated: Date, style: Int = PersonBrief.currentStyle) {
        self.headline = headline
        self.sections = sections
        self.calls = calls
        self.updated = updated
        self.style = style
    }

    enum CodingKeys: String, CodingKey { case headline, sections, calls, updated, style, headlineMoments }

    /// A read in a shape that this build does not know never costs the memory its file: what reads is kept, and a
    /// read with nothing left does not show (`shows`).
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        headline = (try? c?.decodeIfPresent(String.self, forKey: .headline)) ?? ""
        sections = (try? c?.decodeIfPresent(LossyArray<Section>.self, forKey: .sections))?.values ?? []
        calls = (try? c?.decodeIfPresent(Int.self, forKey: .calls)) ?? 0
        updated = (try? c?.decodeIfPresent(Date.self, forKey: .updated)) ?? .distantPast
        style = try? c?.decodeIfPresent(Int.self, forKey: .style)
        headlineMoments = (try? c?.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: .headlineMoments))?.values
    }

    /// Plain text, for Chat and other AI apps.
    public var text: String {
        ([headline] + sections.map { s in
            "\(s.title): " + s.points.map { p in p.text + (p.say?.nonBlank.map { " Try: \($0)" } ?? "") }.joined(separator: " ")
        }).joined(separator: "\n")
    }

    /// Whether the read may show on a page or leave the Mac. The owner's own read always. A read of another person
    /// only in the style of now: an older one retold the calls, and no longer shows anywhere.
    public func shows(ofOwner: Bool) -> Bool {
        guard !headline.isEmpty || !sections.isEmpty else { return false }
        return ofOwner || (style ?? 1) >= Self.currentStyle
    }
}

/// Writes and updates the coach's read of the owner: how other people can best work with them. The read of every
/// other person is `PersonReadWriter`'s.
public struct PersonBriefWriter: Sendable {
    /// Recent calls carry the most signal; older ones are already in the earlier brief.
    static let maxCalls = 12
    static let summaryCharacters = 800
    static let maxLines = 15
    static let lineCharacters = 300
    /// Two calls show a pattern; one is an anecdote.
    static let minimumCalls = 2
    static let minimumGap: TimeInterval = 20 * 3600
    /// Short enough to read before a call.
    public static let maxSections = 4
    public static let maxPoints = 2

    /// This writer writes the owner's read and no other.
    public struct NotTheOwner: Error, CustomStringConvertible {
        public var description: String { "The read of another person is not written here." }
    }

    private let llm: any LanguageModel
    private let ownerName: String

    public init(llm: any LanguageModel, ownerName: String) {
        self.llm = llm
        self.ownerName = ownerName
    }

    /// The owner, when a call ended since their read (or they have none) and no read was written in the last day:
    /// their read is how other people can best work with them. Nobody else: another person's read is due by
    /// `PersonReadRun`, with its bar and its own cadence.
    public static func due(profile: CoachProfile, records: [CallRecord], owner: String, now: Date = Date(), saved: CoachPeople = .none) -> [String] {
        let mine = records.filter { $0.status == .written && $0.speakerNames.values.contains(owner) }
        guard mine.count >= minimumCalls, let last = mine.map(\.end).max() else { return [] }
        guard let brief = profile.people[owner]?.brief else { return [owner] }
        if (brief.style ?? 1) < PersonBrief.ownerStyle { return [owner] }
        return last > brief.updated && now.timeIntervalSince(brief.updated) >= minimumGap ? [owner] : []
    }

    /// The owner's read. Any other name throws: no path writes a read of another person in the older form.
    public func brief(for name: String, records: [CallRecord], profile: CoachProfile, now: Date = Date(), saved: CoachPeople = .none) async throws -> PersonBrief {
        guard name == ownerName else { throw NotTheOwner() }
        let shared = records.filter { $0.status == .written && $0.speakerNames.values.contains(name) }.sorted { $0.start > $1.start }
        let used = Array(shared.prefix(Self.maxCalls))
        let ids = Set(used.map(\.id))
        let out = try await llm.json(system: ownerSystem, user: user(used, profile: profile), schema: Self.schema,
                                     effort: .medium, purpose: .coach, as: Output.self)
        let sections = out.sections.prefix(Self.maxSections).map { s in
            PersonBrief.Section(title: s.title, points: s.points.prefix(Self.maxPoints).map {
                PersonBrief.Point(text: $0.text, callID: ids.contains($0.call_id) ? $0.call_id : nil)
            })
        }
        return PersonBrief(headline: out.headline, sections: Array(sections), calls: shared.count, updated: now, style: PersonBrief.ownerStyle)
    }

    /// The read as the coach would give someone who asked how to work with the owner.
    private var ownerSystem: String {
        let first = ownerName.split(separator: " ").first.map(String.init) ?? ownerName
        return """
        You are \(ownerName)'s communication coach. Someone who works with \(ownerName) asks you how best to work \
        with them. Write your current understanding of \(first)'s working style and general expectations, as they \
        show across their calls. This is about the person, not the tasks: never describe what \(first) is working \
        on, a project, a number, or a deadline, except as a brief example in parentheses. Write what will still be \
        true next month, in the third person.
        headline: the best way to work with \(first), at most 12 words.
        sections: 2 to 4, in this order, only when the calls support them: "How to engage them" (what lands with \
        \(first): format, order, level of detail, timing), "How they engage" (their style: direct, detailed, quiet, \
        quick to decide, how they push back), "What they expect" (from the people they work with: follow-through, \
        preparation, updates), and "Watch out for" only when there is something real. Each section has 1 or 2 \
        points, each at most 18 words. Fewer, sharper points beat many.
        call_id is the call that shows a point best, exactly as listed, or "" when it shows across several. Never \
        judge character. Name \(first) once in a point; after that write "he" or "she" when the first name or the \
        calls make clear which it is, and "they" when it is not clear. Write plain, short sentences. When an earlier read is given, keep what still holds and change what the new calls change.
        """
    }

    private func user(_ calls: [CallRecord], profile: CoachProfile) -> String {
        let name = ownerName
        let first = name.split(separator: " ").first.map(String.init) ?? name
        var parts: [String] = []
        if let summary = profile.summary.nonBlank { parts.append("## Your coaching profile of \(first)\n" + summary) }
        if !profile.patterns.isEmpty {
            parts.append("## Patterns you track\n" + profile.patterns.map { "- \($0.name): \($0.note)" }.joined(separator: "\n"))
        }
        let facts = profile.facts.map { "- \($0.text)" }
        if !facts.isEmpty { parts.append("## What \(first) told you\n" + facts.joined(separator: "\n")) }
        if let brief = profile.people[name]?.brief { parts.append("## Your earlier read\n" + brief.text) }
        parts.append(callsText(name, calls))
        return parts.joined(separator: "\n\n")
    }

    private func callsText(_ name: String, _ calls: [CallRecord]) -> String {
        "## Calls \(name == ownerName ? "of" : "with") \(name), newest first\n" + calls.map { r in
            let others = Set(r.speakerNames.values).subtracting([ownerName, name]).sorted()
            var block = "call_id: \(r.id) | \(r.start.formatted(.dateTime.month(.abbreviated).day())) | \(r.title)"
            if !others.isEmpty { block += " | also: \(others.joined(separator: ", "))" }
            if let s = r.summary { block += "\n" + String(s.prefix(Self.summaryCharacters)) }
            let keys = Set(r.speakerNames.filter { $0.value == name }.keys)
            let lines = r.utterances.filter { keys.contains($0.speakerKey) }.sorted { $0.text.count > $1.text.count }.prefix(Self.maxLines)
                .sorted { $0.start < $1.start }.map { "- " + String($0.text.prefix(Self.lineCharacters)) }
            if !lines.isEmpty { block += "\nTheir words:\n" + lines.joined(separator: "\n") }
            return block
        }.joined(separator: "\n\n")
    }

    static var schema: [String: Any] {
        Schema.object([
            "headline": Schema.string,
            "sections": Schema.array(Schema.object([
                "title": Schema.string,
                "points": Schema.array(Schema.object(["text": Schema.string, "call_id": Schema.string])),
            ])),
        ])
    }

    private struct Output: Decodable {
        let headline: String
        let sections: [SectionOut]
    }

    private struct SectionOut: Decodable {
        let title: String
        let points: [PointOut]
    }

    private struct PointOut: Decodable {
        let text, call_id: String
    }
}
