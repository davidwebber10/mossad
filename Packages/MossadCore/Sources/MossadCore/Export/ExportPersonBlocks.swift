import Foundation

/// The first-page head of a person: the name, the archetype with its line and its two sentences, and the band's
/// figures. As the first block of a document it takes the place of the document's header, under the document's eyebrow.
public struct ExportHero: Equatable, Sendable {
    public var name: String
    /// The job title and the company.
    public var subtitle: String?
    /// A second, quieter line under the subtitle, such as the addresses.
    public var detail: String?
    public var monogram: String?
    /// The small label over the archetype, "How Sam works".
    public var label: String?
    public var archetype: String?
    public var line: String?
    public var superpower: String?
    public var superpowerLabel: String
    public var kryptonite: String?
    public var kryptoniteLabel: String
    public var figures: [ExportTile]

    public init(name: String, subtitle: String? = nil, detail: String? = nil, monogram: String? = nil, label: String? = nil,
                archetype: String? = nil, line: String? = nil, superpower: String? = nil, superpowerLabel: String = "Superpower",
                kryptonite: String? = nil, kryptoniteLabel: String = "Kryptonite", figures: [ExportTile] = []) {
        self.name = name
        self.subtitle = subtitle?.nonBlank
        self.detail = detail?.nonBlank
        self.monogram = monogram?.nonBlank
        self.label = label?.nonBlank
        self.archetype = archetype?.nonBlank
        self.line = line?.nonBlank
        self.superpower = superpower?.nonBlank
        self.superpowerLabel = superpowerLabel
        self.kryptonite = kryptonite?.nonBlank
        self.kryptoniteLabel = kryptoniteLabel
        self.figures = Array(figures.prefix(4))
    }

    /// The panel shows only with an archetype: its line and its two sentences mean nothing alone.
    var hasPanel: Bool { archetype != nil }

    /// The Superpower and the Kryptonite, each with its label, in the order they are drawn.
    var powers: [ExportFact] {
        guard hasPanel else { return [] }
        return [superpower.map { ExportFact(superpowerLabel, $0) }, kryptonite.map { ExportFact(kryptoniteLabel, $0) }].compactMap { $0 }
    }

    var allText: [String] {
        guard !name.isEmpty else { return [] }
        var out = [monogram, name, subtitle, detail].compactMap { $0 }
        if hasPanel { out += [label, archetype, line].compactMap { $0 } + powers.flatMap { [$0.label, $0.value] } }
        return out + figures.flatMap(\.allText)
    }
}

/// One dial of a person's style: two words, where the person sits between them, and where the owner does.
public struct ExportDial: Equatable, Sendable {
    public enum Lean: Sendable { case left, right, none }

    public var left: String
    public var right: String
    /// 0 is the left end, 1 the right; nil is not known.
    public var value: Double?
    /// The owner's place on the same track, drawn as a ring.
    public var owner: Double?
    public var leans: Lean

    public init(left: String, right: String, value: Double?, owner: Double? = nil, leans: Lean = .none) {
        self.left = left
        self.right = right
        self.value = Self.place(value)
        self.owner = Self.place(owner)
        self.leans = leans
    }

    private static func place(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
    }

    /// The note under a group of dials when one of them has no dot.
    static let unknownNote = "No dot: not known yet"
    static let ownerWord = "You"

    /// The words under a group: whose mark is whose when the owner has one, and what no dot means.
    static func legend(_ dials: [ExportDial], name: String) -> [String] {
        guard !dials.isEmpty else { return [] }
        var out: [String] = []
        if dials.contains(where: { $0.owner != nil }) { out += [name, ownerWord].filter { !$0.isEmpty } }
        if dials.contains(where: { $0.value == nil }) { out.append(unknownNote) }
        return out
    }
}

/// A phrase the person says often, with how often; weight 1 is drawn the largest, 3 the smallest.
public struct ExportPhrase: Equatable, Sendable {
    public var text: String
    public var count: Int
    public var weight: Int

    public init(_ text: String, count: Int, weight: Int = 3) {
        self.text = text
        self.count = count
        self.weight = min(max(weight, 1), 3)
    }

    var quoted: String { "\u{201C}\(text)\u{201D}" }
    var countText: String { "\(count)\u{00D7}" }
}

/// The meetings of each week as bars, oldest first, with the state of the rhythm and a few facts under it.
public struct ExportWeeks: Equatable, Sendable {
    public enum Tone: Sendable { case good, attention, plain }

    /// A name under the bar at `index`, such as the month of its first week.
    public struct Label: Equatable, Sendable {
        public var index: Int
        public var text: String

        public init(index: Int, text: String) {
            self.index = index
            self.text = text
        }
    }

    public var counts: [Int]
    public var labels: [Label]
    public var state: String?
    public var stateTone: Tone
    public var facts: [ExportFact]

    public init(counts: [Int], labels: [Label] = [], state: String? = nil, stateTone: Tone = .plain, facts: [ExportFact] = []) {
        self.counts = counts.map { max($0, 0) }
        self.labels = labels.filter { counts.indices.contains($0.index) && !$0.text.isEmpty }.sorted { $0.index < $1.index }
        self.state = state?.nonBlank
        self.stateTone = stateTone
        self.facts = Array(facts.prefix(3))
    }

    var allText: [String] {
        guard !counts.isEmpty else { return [] }
        return [state].compactMap { $0 } + labels.map(\.text) + facts.flatMap { [$0.value, $0.label] }
    }
}

/// One sentence about the owner and the person: where their habits differ or match, and what to do about it.
public struct ExportPair: Equatable, Sendable {
    public var differs: Bool
    public var text: String
    public var tip: String?

    public init(differs: Bool, text: String, tip: String? = nil) {
        self.differs = differs
        self.text = text
        self.tip = tip?.nonBlank
    }
}

/// Two shares of one whole as one bar in two tones, such as who talks in the 1:1s.
public struct ExportSplit: Equatable, Sendable {
    public var left: Double
    public var right: Double
    public var leftLabel: String
    public var rightLabel: String
    public var caption: String?

    /// The shares add to at most 1: past it, both shrink in proportion.
    public init(left: Double, right: Double, leftLabel: String, rightLabel: String, caption: String? = nil) {
        let l = left.isFinite ? max(left, 0) : 0, r = right.isFinite ? max(right, 0) : 0
        let over = max(l + r, 1)
        self.left = l / over
        self.right = r / over
        self.leftLabel = leftLabel
        self.rightLabel = rightLabel
        self.caption = caption?.nonBlank
    }

    var isEmpty: Bool { left + right <= 0 }

    var allText: [String] {
        isEmpty ? [] : [leftLabel, rightLabel].filter { !$0.isEmpty } + [caption].compactMap { $0 }
    }
}

/// The coach's read of a person: one headline, then sections of points, each point with what to try and its proof.
public struct ExportRead: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var text: String
        /// One sentence to say or do, drawn after "Try:".
        public var say: String?
        /// The moments behind the point, each one line as the caller wrote it: "Dec 3 · “what does that compare with?”".
        public var proofs: [String]

        public init(_ text: String, say: String? = nil, proofs: [String] = []) {
            self.text = text
            self.say = say?.nonBlank
            self.proofs = proofs.filter { !$0.isEmpty }
        }
    }

    public struct Section: Equatable, Sendable {
        public var title: String
        public var points: [Point]

        public init(_ title: String, points: [Point]) {
            self.title = title
            self.points = points.filter { !$0.text.isEmpty }
        }
    }

    public var headline: String?
    public var sections: [Section]

    public init(headline: String? = nil, sections: [Section] = []) {
        self.headline = headline?.nonBlank
        self.sections = sections.filter { !$0.points.isEmpty }
    }

    static let tryWord = "Try:"

    var isEmpty: Bool { headline == nil && sections.isEmpty }

    var allText: [String] {
        [headline].compactMap { $0 } + sections.flatMap { section in
            [section.title] + section.points.flatMap { [$0.text] + ($0.say.map { [Self.tryWord, $0] } ?? []) + $0.proofs }
        }
    }
}
