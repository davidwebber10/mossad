import Foundation

/// The five sections of a person's read, in the order of the page.
public enum PersonReadSection: String, CaseIterable, Sendable {
    case thinks, engages
    case toEngage = "to_engage"
    case expects
    case watchOut = "watch_out"

    /// An advice point rests on an insight and has no moments of its own.
    public var isAdvice: Bool { self == .toEngage }

    /// The letter of a point's name in the draft: "T2", "E1".
    var letter: String {
        switch self {
        case .thinks: "T"
        case .engages: "E"
        case .toEngage: "A"
        case .expects: "X"
        case .watchOut: "W"
        }
    }

    public func title(first: String) -> String {
        switch self {
        case .thinks: "How \(first) thinks"
        case .engages: "How they engage"
        case .toEngage: "How to engage them"
        case .expects: "What they expect"
        case .watchOut: "Watch out for"
        }
    }
}

/// What the writer answered, before any check: each point under its name, with "P1" for the person.
public struct PersonReadDraft: Sendable, Equatable {
    public struct Point: Sendable, Equatable, Identifiable {
        /// "H" for the headline, else the section's letter and the place: "T1", "A2".
        public var id: String
        /// Nil for the headline.
        public var section: PersonReadSection?
        public var text: String
        /// "Try:", only on an advice point.
        public var say: String?
        /// The moment ids as the writer gave them.
        public var cites: [String]
        /// The name of the insight an advice point rests on.
        public var restsOn: String?

        public init(id: String, section: PersonReadSection?, text: String, say: String? = nil, cites: [String] = [], restsOn: String? = nil) {
            self.id = id
            self.section = section
            self.text = text
            self.say = say
            self.cites = cites
            self.restsOn = restsOn
        }
    }

    /// The headline first, then the sections in their order.
    public var points: [Point]

    public init(points: [Point]) { self.points = points }
}

/// A point that the owner does not see, with why. Each reason is a fact that code can verify, never a view of how
/// good the point is.
public struct PersonReadDrop: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        case words(PersonReadWords.Kind)
        case otherPerson
        case notRight
        case fewCalls(Int)
        case freeTip
        case restsOnDropped

        /// For the log: the kind, with no word of the point.
        public var kind: String {
            switch self {
            case .words(let kind): "words." + kind.rawValue
            case .otherPerson: "otherPerson"
            case .notRight: "notRight"
            case .fewCalls: "fewCalls"
            case .freeTip: "freeTip"
            case .restsOnDropped: "restsOnDropped"
            }
        }

        /// For the trial's page.
        public var words: String {
            switch self {
            case .words(let kind): "a word of the privacy list (\(kind.rawValue))"
            case .otherPerson: "the name of another person"
            case .notRight: "the owner said this is not right"
            case .fewCalls(let n): "lines of this person from \(n) \(n == 1 ? "call" : "calls"), not \(PersonReadRules.floorCalls)"
            case .freeTip: "advice that rests on no insight of the answer"
            case .restsOnDropped: "the insight it rests on is not shown"
            }
        }
    }

    public var point: PersonReadDraft.Point
    public var reason: Reason
    /// The word or the name that was found. For the trial only: never in a log.
    public var detail: String?

    public init(point: PersonReadDraft.Point, reason: Reason, detail: String? = nil) {
        self.point = point
        self.reason = reason
        self.detail = detail
    }
}

/// What code verifies of each point of a person's read. None of it grades the writer: an id is a line of the person
/// or it is not, a point has lines from 2 calls or it has not, a word is on the privacy list or it is not. Pure.
public enum PersonReadRules {
    /// What the writer is asked for, and what a pack must be able to give.
    public static let patternCalls = 3
    public static let patternDays = 3
    /// What the writer is asked to keep a point and a "Try:" within. A longer one is kept as it is.
    public static let pointWords = 45
    public static let tryWords = 28
    /// The floor in code against an echo: a point with lines from fewer calls is not shown.
    public static let floorCalls = 2
    /// The part of the content words that makes a point the sentence that the owner refused.
    public static let sameWords = 0.7
    /// The pointers kept on a point: the page shows 2 or 3.
    public static let keptMoments = 6

    /// The line ids in what the writer gave ("C4L17", "c4l17, C9L2", "[C4L17]"), each once, in its order.
    static func ids(_ cites: [String]) -> [String] {
        var out: [String] = []
        for cite in cites {
            let text = cite.uppercased()
            var from = text.startIndex
            while let found = text.range(of: "\\bC[0-9]+L[0-9]+\\b", options: .regularExpression, range: from..<text.endIndex) {
                let id = String(text[found])
                if !out.contains(id) { out.append(id) }
                from = found.upperBound
            }
        }
        return out
    }

    static func name(_ restsOn: String?) -> String { restsOn?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    /// The lines a point stands on: its own, or for an advice point those of the insight it rests on. An id that is
    /// no line of the person in the pack is not among them. Nil for advice with no insight in the draft.
    static func moments(of point: PersonReadDraft.Point, in draft: PersonReadDraft, table: [String: PersonReadEvidence.Moment]) -> [PersonReadEvidence.Moment]? {
        var source = point
        if point.section?.isAdvice == true {
            guard let insight = draft.points.first(where: { $0.id == name(point.restsOn) && $0.section?.isAdvice != true }) else { return nil }
            source = insight
        }
        return ids(source.cites).compactMap { table[$0] }
    }

    /// Words that are a name and also an ordinary word that a sentence can start with ("Will P1 agree?", "Mark the
    /// date."). The first word of a sentence has a capital anyway, so there such a word is read as the word. The cost:
    /// a sentence that starts with one of these as a person's name alone is not found.
    static let sentenceStartWords: Set<String> = [
        // Short names that are the small words of a sentence.
        "an", "so", "do", "to", "he", "my", "in", "on", "no", "go", "oh", "can", "man", "son", "sun",
        "will", "mark", "may", "grant", "bill", "art", "chase", "rich", "dawn", "hope", "faith", "joy", "frank", "sue", "rob", "pat", "drew",
        "skip", "wade", "read", "park", "field", "rush", "pace", "hand", "lay", "win", "head", "back", "deal", "lock", "march",
        "long", "short", "small", "little", "young", "best", "good", "still", "just", "even", "sharp", "strong", "wise", "swift", "bright", "major",
        "low", "light", "close", "black", "white", "green", "gray", "more", "worth", "key",
        "price", "case", "day", "weeks", "love", "grace", "chance", "summer", "april", "june", "august", "miles", "rose",
    ]

    /// The name of another person in a text: the whole name in any case, or one word of it with its capital, when it
    /// is no common word. The first word of a sentence counts too, unless it is also an ordinary word that a sentence
    /// can start with (`sentenceStartWords`).
    static func otherPerson(in text: String, evidence e: PersonReadEvidence) -> String? {
        otherPerson(in: text, names: e.names, own: e.name)
    }

    /// `names`: the other people. `own`: the person's own name, whose words are no other person's.
    static func otherPerson(in text: String, names: Set<String>, own name: String) -> String? {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        for name in names.sorted() where name.contains(" ") {
            if plain.range(of: "\\b" + NSRegularExpression.escapedPattern(for: name) + "\\b", options: [.regularExpression, .caseInsensitive]) != nil { return name }
        }
        let own = Set(name.lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
        let parts = Set(names.flatMap { $0.split(whereSeparator: \.isWhitespace).map { $0.lowercased() } }.filter { $0.count >= 2 }).subtracting(own)
        var start = true, word = ""
        func found() -> String? {
            defer { word = "" }
            guard let head = word.first, head.isUppercase else { return nil }
            let key = word.lowercased().replacingOccurrences(of: "'s", with: "")
            guard parts.contains(key), !PersonaWords.common.contains(key) else { return nil }
            return start && sentenceStartWords.contains(key) ? nil : word
        }
        for ch in plain + " " {
            if ch.isLetter || ch.isNumber || ((ch == "'" || ch == "-") && !word.isEmpty) {
                word.append(ch)
                continue
            }
            if !word.isEmpty {
                if let name = found() { return name }
                start = false
            }
            if ".?!:\"'\u{201C}(".contains(ch) { start = true }
        }
        return nil
    }

    // MARK: The verification

    /// Each point of a draft with the ids that are lines of the person, and the points that are not shown. `removed`:
    /// the cited ids that are no line of the person in the pack.
    static func verify(_ draft: PersonReadDraft, evidence e: PersonReadEvidence) -> (kept: [PersonReadDraft.Point], dropped: [PersonReadDrop], removed: Int) {
        let table = e.table
        var removed = 0
        var checked = draft
        for i in checked.points.indices {
            let cited = ids(checked.points[i].cites)
            let real = cited.filter { table[$0] != nil }
            // What is no id at all ("the third call") is counted with the ids that are not there.
            let loose = checked.points[i].cites.filter { ids([$0]).isEmpty && $0.nonBlank != nil }.count
            removed += cited.count - real.count + loose
            checked.points[i].cites = real
        }
        var kept: [PersonReadDraft.Point] = [], dropped: [PersonReadDrop] = []
        for point in checked.points {
            let whole = [point.text, point.say ?? ""].joined(separator: " ")
            if let hit = PersonReadWords.banned(in: whole) {
                dropped.append(PersonReadDrop(point: point, reason: .words(hit.kind), detail: hit.word))
            } else if let name = otherPerson(in: whole, evidence: e) {
                dropped.append(PersonReadDrop(point: point, reason: .otherPerson, detail: name))
            } else if e.notTrue.contains(where: { PersonReadWords.likeness($0, point.text) >= sameWords }) {
                dropped.append(PersonReadDrop(point: point, reason: .notRight))
            } else if point.section?.isAdvice == true {
                if moments(of: point, in: checked, table: table) == nil { dropped.append(PersonReadDrop(point: point, reason: .freeTip)) } else { kept.append(point) }
            } else {
                let calls = Set((moments(of: point, in: checked, table: table) ?? []).map(\.call.id)).count
                if calls < floorCalls { dropped.append(PersonReadDrop(point: point, reason: .fewCalls(calls))) } else { kept.append(point) }
            }
        }
        // An advice point whose insight is not shown goes too.
        let names = Set(kept.filter { $0.section?.isAdvice != true }.map(\.id))
        for p in kept where p.section?.isAdvice == true && !names.contains(name(p.restsOn)) { dropped.append(PersonReadDrop(point: p, reason: .restsOnDropped)) }
        kept.removeAll { $0.section?.isAdvice == true && !names.contains(name($0.restsOn)) }
        let order = Dictionary(uniqueKeysWithValues: checked.points.enumerated().map { ($0.element.id, $0.offset) })
        return (kept, dropped.sorted { (order[$0.point.id] ?? 0) < (order[$1.point.id] ?? 0) }, removed)
    }

    // MARK: The read

    /// "P1" as the person's first name and "the Owner" as "you": only after every check.
    static func named(_ text: String, first: String) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for (pattern, with) in [("\\b([Tt]he )?Owner's\\b", "your"), ("\\b([Tt]he )?Owner is\\b", "you are"), ("\\b([Tt]he )?Owner has\\b", "you have"),
                                ("\\b([Tt]he )?Owner does\\b", "you do"), ("\\b([Tt]he )?Owner was\\b", "you were"), ("\\b([Tt]he )?Owner\\b", "you"),
                                ("\\bP1\\b", first)] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        if let head = out.first, head.isLowercase { out = head.uppercased() + out.dropFirst() }
        return out
    }

    /// The pointers a point keeps: one from each call first, so the page's 2 or 3 are from different calls.
    static func pointers(_ moments: [PersonReadEvidence.Moment]) -> [PersonaPointer] {
        var seen: Set<String> = [], first: [PersonaPointer] = [], rest: [PersonaPointer] = []
        for m in moments {
            if seen.insert(m.call.id).inserted { first.append(m.pointer) } else { rest.append(m.pointer) }
        }
        return Array((first + rest).prefix(keptMoments))
    }

    /// The read from the points that are shown: a headline, or at least one section with a point; else nil. With no
    /// headline, the first insight of how the person thinks is the headline and leaves its section. `kept` is what
    /// `verify` gave: each point with its real ids only.
    static func brief(from kept: [PersonReadDraft.Point], evidence e: PersonReadEvidence, now: Date) -> PersonBrief? {
        var kept = kept
        let draft = PersonReadDraft(points: kept)
        let table = e.table, first = e.first
        var headline = kept.first { $0.section == nil }
        if headline == nil {
            func count(_ s: PersonReadSection) -> Int { kept.filter { $0.section == s }.count }
            let from: PersonReadSection? = count(.thinks) >= 2 ? .thinks : count(.engages) >= 2 ? .engages : count(.thinks) == 1 ? .thinks : count(.engages) == 1 ? .engages : nil
            if let from, let i = kept.firstIndex(where: { $0.section == from }) { headline = kept.remove(at: i) }
        }
        kept.removeAll { $0.section == nil }

        func point(_ p: PersonReadDraft.Point) -> PersonBrief.Point {
            let moments = moments(of: p, in: draft, table: table) ?? []
            var out = PersonBrief.Point(text: named(p.text, first: first), moments: pointers(moments), say: p.say.map { named($0, first: first) })
            out.calls = Set(moments.map(\.call.id)).count
            return out
        }
        var made: [String: PersonBrief.Point] = [:]
        if let headline { made[headline.id] = point(headline) }
        var sections: [PersonBrief.Section] = []
        for section in PersonReadSection.allCases {
            let points = kept.filter { $0.section == section }.map { p -> PersonBrief.Point in
                var out = point(p)
                if section.isAdvice { out.restsOn = made[name(p.restsOn)]?.id }
                made[p.id] = out
                return out
            }
            if !points.isEmpty { sections.append(PersonBrief.Section(title: section.title(first: first), points: points)) }
        }
        let top = headline.flatMap { made[$0.id] }
        guard top != nil || !sections.isEmpty else { return nil }
        var brief = PersonBrief(headline: top?.text ?? "", sections: sections, calls: e.bar.calls, updated: now)
        brief.headlineMoments = top?.moments
        return brief
    }
}
