import Foundation

/// The five sections of a person's read, in the order of the page.
public enum PersonReadSection: String, CaseIterable, Sendable {
    case thinks, engages
    case toEngage = "to_engage"
    case expects
    case watchOut = "watch_out"

    public var limit: Int { self == .thinks ? 4 : 3 }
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

/// The judge's questions. Any yes drops the point.
public enum PersonReadQuestion: String, CaseIterable, Sendable {
    case platitude, echo, subject, beyond, pressure

    public var words: String {
        switch self {
        case .platitude: "a platitude: true of most people"
        case .echo: "an echo of one event or one subject"
        case .subject: "about the subject, not the person"
        case .beyond: "more than the moments show"
        case .pressure: "advice that is pressure"
        }
    }
}

/// A point that does not go into the read, with why.
public struct PersonReadDrop: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        case empty
        case tooLong(words: Int)
        case words(PersonReadWords.Kind)
        case pressure
        case subject
        case notRight
        case repeats
        case noMoment
        case freeTip
        case fewCalls(Int)
        case fewDays(Int)
        case oneSeries
        case likeOthers(people: Int)
        case overLimit
        case judge([PersonReadQuestion])
        case noAnswer
        case restsOnDropped

        /// For the log: the kind, with no word of the point.
        public var kind: String {
            switch self {
            case .empty: "empty"
            case .tooLong: "tooLong"
            case .words(let kind): "words." + kind.rawValue
            case .pressure: "pressure"
            case .subject: "subject"
            case .notRight: "notRight"
            case .repeats: "repeats"
            case .noMoment: "noMoment"
            case .freeTip: "freeTip"
            case .fewCalls: "fewCalls"
            case .fewDays: "fewDays"
            case .oneSeries: "oneSeries"
            case .likeOthers: "likeOthers"
            case .overLimit: "overLimit"
            case .judge: "judge"
            case .noAnswer: "noAnswer"
            case .restsOnDropped: "restsOnDropped"
            }
        }

        public var byJudge: Bool {
            switch self {
            case .judge, .noAnswer: true
            default: false
            }
        }

        /// For the trial's page: who dropped it and why.
        public var words: String {
            switch self {
            case .empty: "code: no words"
            case .tooLong(let n): "code: too long (\(n) words)"
            case .words(let kind): "code: a word of the fixed list (\(kind.rawValue))"
            case .pressure: "code: words of pressure"
            case .subject: "code: names a subject (a tag, a proper noun, or a person)"
            case .notRight: "code: the owner said this is not right"
            case .repeats: "code: says what an earlier point says"
            case .noMoment: "code: cites a moment that is not a line of this person"
            case .freeTip: "code: advice that rests on no named insight"
            case .fewCalls(let n): "code: moments from \(n) calls, not \(PersonReadRules.patternCalls)"
            case .fewDays(let n): "code: moments on \(n) days, not \(PersonReadRules.patternDays)"
            case .oneSeries: "code: moments from one series only"
            case .likeOthers(let n): "code: the same words as a point of \(n) other people"
            case .overLimit: "code: more points than the section takes"
            case .judge(let yes): "the judge: " + yes.map(\.words).joined(separator: "; ")
            case .noAnswer: "the judge: gave no answer for it"
            case .restsOnDropped: "code: the insight it rests on was dropped"
            }
        }
    }

    public var point: PersonReadDraft.Point
    public var reason: Reason
    /// The word or the name that failed. For the trial only: never in a log.
    public var detail: String?
    /// In a trial, what the judge said of a point that code had already dropped.
    public var alsoJudge: Reason?

    public init(point: PersonReadDraft.Point, reason: Reason, detail: String? = nil) {
        self.point = point
        self.reason = reason
        self.detail = detail
    }
}

/// The checks that code makes on each point of a person's read. Pure.
public enum PersonReadRules {
    public static let patternCalls = 3
    public static let patternDays = 3
    public static let patternSeries = 2
    public static let insightWords = 34
    public static let tryWords = 22
    /// The part of the content words that makes two points one point.
    public static let sameWords = 0.7
    public static let sameAsPeople = 2
    public static let minimumSections = 2
    /// The pointers kept on a point: the page shows 2 or 3.
    public static let keptMoments = 6

    static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// The moment ids of a point: "M12", from any form the writer gave ("m12", "M12, M14"). Nil when a part is no id.
    static func ids(_ cites: [String]) -> [String]? {
        var out: [String] = []
        for cite in cites {
            for part in cite.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) {
                guard part.hasPrefix("M"), part.count > 1, part.dropFirst().allSatisfy(\.isNumber) else { return nil }
                if !out.contains(part) { out.append(part) }
            }
        }
        return out
    }

    /// The moments a point stands on: its own, or for an advice point those of the insight it rests on. Nil when
    /// an id is no line of the person, or the insight is not in the draft.
    static func moments(of point: PersonReadDraft.Point, in draft: PersonReadDraft, table: [String: PersonReadEvidence.Moment]) -> [PersonReadEvidence.Moment]? {
        var source = point
        if point.section?.isAdvice == true {
            guard let name = point.restsOn?.uppercased().trimmingCharacters(in: .whitespaces),
                  let insight = draft.points.first(where: { $0.id == name && ($0.section == .thinks || $0.section == .engages) }) else { return nil }
            source = insight
        }
        guard let ids = ids(source.cites) else { return nil }
        var out: [PersonReadEvidence.Moment] = []
        for id in ids {
            guard let m = table[id] else { return nil }
            out.append(m)
        }
        return out
    }

    // MARK: The subject

    private static let allowedCapitals: Set<String> = ["P1", "P1's", "Owner", "Owner's", "I", "I'm", "I'd", "I'll", "I've", "OK", "Try"]

    /// The first word of the text that names a subject: a topic tag; a capitalised word that is not the first of a
    /// sentence (outside a quote any such word, inside a quote one of a meeting title); or another person's name.
    static func subject(in text: String, evidence e: PersonReadEvidence) -> String? {
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
        let lower = " " + plain.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) } + " "
        for tag in e.tags.sorted() where tag.count >= 3 && !PersonReadWords.plain.contains(tag) {
            let spaced = tag.map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }.split(separator: " ").joined(separator: " ")
            if !spaced.isEmpty, lower.contains(" \(spaced) ") { return tag }
        }
        let nameWords = Set(e.names.flatMap { $0.split(whereSeparator: \.isWhitespace).map { $0.lowercased() } }.filter { $0.count >= 2 })

        var start = true, quoted = false
        var i = plain.startIndex
        while i < plain.endIndex {
            let ch = plain[i]
            if ch == "\"" || ch == "'" { quoted.toggle(); i = plain.index(after: i); continue }
            guard ch.isLetter || ch.isNumber else {
                if ".?!".contains(ch) { start = true }
                i = plain.index(after: i)
                continue
            }
            var j = i
            while j < plain.endIndex, plain[j].isLetter || plain[j].isNumber || plain[j] == "'" || plain[j] == "-" { j = plain.index(after: j) }
            // An apostrophe at the end of a word closes a quote.
            if plain[plain.index(before: j)] == "'" { j = plain.index(before: j) }
            let word = String(plain[i..<j]), key = word.lowercased().replacingOccurrences(of: "'s", with: "")
            defer { start = false; i = j }
            guard let head = word.first, head.isUppercase, !allowedCapitals.contains(word) else { continue }
            let common = PersonReadWords.plain.contains(key)
            if nameWords.contains(key), !common { return word }
            if start { continue }
            if quoted {
                if e.titleWords.contains(key), !common { return word }
            } else {
                return word
            }
        }
        return nil
    }

    // MARK: One point

    /// The checks of one point that need no request, the cheap ones first. Nil: the point passes.
    static func check(_ point: PersonReadDraft.Point, in draft: PersonReadDraft, evidence e: PersonReadEvidence,
                      table: [String: PersonReadEvidence.Moment]) -> PersonReadDrop? {
        func drop(_ reason: PersonReadDrop.Reason, _ detail: String? = nil) -> PersonReadDrop { PersonReadDrop(point: point, reason: reason, detail: detail) }
        let text = point.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return drop(.empty) }
        let words = wordCount(text)
        if words > insightWords { return drop(.tooLong(words: words)) }
        let whole = [text, point.say ?? ""].joined(separator: " ")
        if let hit = PersonReadWords.banned(in: whole) { return drop(.words(hit.kind), hit.word) }
        if point.section?.isAdvice == true, let hit = PersonReadWords.pressure(in: whole) { return drop(.pressure, hit) }
        if let word = subject(in: text, evidence: e) ?? point.say.flatMap({ subject(in: $0, evidence: e) }) { return drop(.subject, word) }
        if e.notTrue.contains(where: { PersonReadWords.likeness($0, text) >= sameWords }) { return drop(.notRight) }

        if point.section?.isAdvice == true, point.restsOn?.nonBlank == nil { return drop(.freeTip) }
        guard let moments = moments(of: point, in: draft, table: table) else { return drop(point.section?.isAdvice == true ? .freeTip : .noMoment) }
        if point.section?.isAdvice != true {
            let calls = Set(moments.map(\.call.id)).count, days = Set(moments.map(\.call.day)).count
            if calls < patternCalls { return drop(.fewCalls(calls)) }
            if days < patternDays { return drop(.fewDays(days)) }
            if e.seriesCount >= patternSeries, Set(moments.map(\.call.series)).count < patternSeries { return drop(.oneSeries) }
        }
        let like = e.otherReads.filter { $0.contains { PersonReadWords.likeness($0, text) >= sameWords } }.count
        if like >= sameAsPeople { return drop(.likeOthers(people: like)) }
        return nil
    }

    /// The checks of every point of a draft, in its order. A "Try:" that is too long goes and its point stays.
    static func check(_ draft: PersonReadDraft, evidence e: PersonReadEvidence) -> (kept: [PersonReadDraft.Point], dropped: [PersonReadDrop]) {
        let table = e.table
        var kept: [PersonReadDraft.Point] = [], dropped: [PersonReadDrop] = [], count: [PersonReadSection: Int] = [:]
        for var point in draft.points {
            if let say = point.say, say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || wordCount(say) > tryWords { point.say = nil }
            if let section = point.section, count[section, default: 0] >= section.limit {
                dropped.append(PersonReadDrop(point: point, reason: .overLimit))
                continue
            }
            if let section = point.section { count[section, default: 0] += 1 }
            if let d = check(point, in: draft, evidence: e, table: table) {
                dropped.append(d)
            } else if kept.contains(where: { PersonReadWords.likeness($0.text, point.text) >= sameWords }) {
                dropped.append(PersonReadDrop(point: point, reason: .repeats))
            } else {
                kept.append(point)
            }
        }
        return (kept, dropped)
    }

    /// An advice point whose insight is gone goes too.
    static func withoutOrphans(_ kept: [PersonReadDraft.Point]) -> (kept: [PersonReadDraft.Point], dropped: [PersonReadDrop]) {
        let names = Set(kept.map(\.id))
        var out: [PersonReadDraft.Point] = [], dropped: [PersonReadDrop] = []
        for p in kept {
            if p.section?.isAdvice == true, !names.contains(p.restsOn?.uppercased().trimmingCharacters(in: .whitespaces) ?? "") {
                dropped.append(PersonReadDrop(point: p, reason: .restsOnDropped))
            } else {
                out.append(p)
            }
        }
        return (out, dropped)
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

    /// The read from the points that passed every check, or nil with fewer than 2 sections. A headline that did
    /// not pass is the first insight of how the person thinks, which leaves its section.
    static func brief(from kept: [PersonReadDraft.Point], draft: PersonReadDraft, evidence e: PersonReadEvidence, now: Date) -> PersonBrief? {
        var kept = kept
        let table = e.table, first = e.first
        var headline = kept.first { $0.section == nil }
        if headline == nil {
            func count(_ s: PersonReadSection) -> Int { kept.filter { $0.section == s }.count }
            let from: PersonReadSection? = count(.thinks) >= 2 ? .thinks : count(.engages) >= 2 ? .engages : count(.thinks) == 1 ? .thinks : count(.engages) == 1 ? .engages : nil
            guard let from, let i = kept.firstIndex(where: { $0.section == from }) else { return nil }
            headline = kept.remove(at: i)
        }
        guard let headline else { return nil }
        kept.removeAll { $0.section == nil }

        func point(_ p: PersonReadDraft.Point) -> PersonBrief.Point {
            let moments = moments(of: p, in: draft, table: table) ?? []
            var out = PersonBrief.Point(text: named(p.text, first: first), moments: pointers(moments), say: p.say.map { named($0, first: first) })
            out.calls = Set(moments.map(\.call.id)).count
            return out
        }
        var made: [String: PersonBrief.Point] = [headline.id: point(headline)]
        var sections: [PersonBrief.Section] = []
        for section in PersonReadSection.allCases {
            let points = kept.filter { $0.section == section }.map { p -> PersonBrief.Point in
                var out = point(p)
                if section.isAdvice { out.restsOn = made[p.restsOn?.uppercased().trimmingCharacters(in: .whitespaces) ?? ""]?.id }
                made[p.id] = out
                return out
            }
            if !points.isEmpty { sections.append(PersonBrief.Section(title: section.title(first: first), points: points)) }
        }
        guard sections.count >= minimumSections, let top = made[headline.id] else { return nil }
        var brief = PersonBrief(headline: top.text, sections: sections, calls: e.bar.calls, updated: now)
        brief.headlineMoments = top.moments
        return brief
    }
}
