import Foundation

/// What the filter hides. The label stands in the transcript in place of what was said.
public enum SensitiveKind: String, Codable, CaseIterable, Sendable {
    case card, expiry, code, socialSecurity, key, password

    public var label: String {
        switch self {
        case .card: "[card number]"
        case .expiry: "[expiry date]"
        case .code: "[security code]"
        case .socialSecurity: "[Social Security number]"
        case .key: "[secret key]"
        case .password: "[password]"
        }
    }
}

/// Finds card numbers (with the expiry date and the code that follow), US Social Security numbers, and secret keys
/// in what was said or shown, and puts a label in their place. Pure: no file, no network, no setting.
///
/// A number is read across lines: people pause in the middle of a card number, and the transcript then has it on two
/// lines. A card needs a real network's prefix and length and the check digit; a number with one digit heard wrong
/// counts only where a card is spoken of. It cannot find everything, and a password in plain words it cannot see.
public enum SensitiveNumbers {
    public struct Result: Equatable, Sendable {
        public var utterances: [Utterance]
        /// How many of each kind, for the log: never what they were.
        public var kinds: [SensitiveKind: Int]
    }

    public struct TextResult: Equatable, Sendable {
        public var text: String
        public var kinds: [SensitiveKind: Int]
        /// What was hidden, to find it in the picture. Never saved and never logged.
        var removed: [String] = []
    }

    /// Silence this much around a hidden word: word times are not exact.
    public static let margin: TimeInterval = 0.15
    /// Two groups of one number are at most this far apart.
    static let maxPause: TimeInterval = 12
    /// The expiry date and the code come within this time after the number.
    static let afterCard: TimeInterval = 60
    /// A word such as "card" or "social" speaks of a number this long after it.
    static let cueReach: TimeInterval = 45

    // MARK: The calls

    public static func hide(_ utterances: [Utterance]) -> Result {
        var scan = Scan(lines: utterances.map(Line.init), isText: false)
        scan.run()
        guard !scan.hits.isEmpty else { return Result(utterances: utterances, kinds: [:]) }
        var out = utterances
        for (i, hits) in Dictionary(grouping: scan.hits, by: \.line) { out[i] = scan.lines[i].replaced(hits, in: utterances[i]) }
        return Result(utterances: out, kinds: scan.kinds)
    }

    /// Text with no times: a screen's text, or notes.
    public static func hide(_ text: String) -> TextResult {
        var kinds: [SensitiveKind: Int] = [:]
        // A private key has many lines, so it goes before the text is split.
        let blocks = Keys.block.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var whole = text, removed: [String] = []
        for m in blocks.reversed() {
            guard let range = Range(m.range, in: whole) else { continue }
            removed.append(String(whole[range]))
            whole.replaceSubrange(range, with: SensitiveKind.key.label)
            kinds[.key, default: 0] += 1
        }
        let parts = whole.components(separatedBy: "\n")
        // A line of text counts as a few seconds, so the same reach rules hold.
        let lines = parts.enumerated().map { i, s in Line(text: s, start: Double(i) * 5, end: Double(i) * 5 + 4) }
        var scan = Scan(lines: lines, isText: true)
        scan.run()
        guard !scan.hits.isEmpty || !kinds.isEmpty else { return TextResult(text: text, kinds: [:]) }
        var out = parts
        for (i, hits) in Dictionary(grouping: scan.hits, by: \.line) {
            out[i] = scan.lines[i].replacedText(hits)
            removed += hits.map { String(scan.lines[i].text[$0.range]) }
        }
        return TextResult(text: out.joined(separator: "\n"), kinds: kinds.merging(scan.kinds, uniquingKeysWith: +), removed: removed)
    }

    /// Both tracks read together: the one side says the number, and the other side repeats the code.
    static func hide(_ tracks: [Track: [Utterance]]) -> (tracks: [Track: [Utterance]], kinds: [SensitiveKind: Int]) {
        let order = [Track.me, .them].filter { tracks[$0] != nil }
        let found = hide(order.flatMap { tracks[$0]! })
        var out: [Track: [Utterance]] = [:], rest = found.utterances[...]
        for track in order {
            let n = tracks[track]!.count
            out[track] = Array(rest.prefix(n))
            rest = rest.dropFirst(n)
        }
        return (out, found.kinds)
    }

    /// "1 card number, 2 keys": for the log, only the kinds and how many.
    static func summary(_ kinds: [SensitiveKind: Int]) -> String {
        SensitiveKind.allCases.compactMap { k in kinds[k].map { "\($0) \(k.label.trimmingCharacters(in: ["[", "]"]))" } }.joined(separator: ", ")
    }

    /// The seconds of the recording where a hidden thing was said, from the labels: so a run that stopped between the
    /// transcript and the silence finds them again. A line with no word times counts whole when it is short; in a long
    /// one, only `guessWindow` around each label's place in the text goes, so the rest of what was said stays.
    public static func spans(in utterances: [Utterance]) -> [ClosedRange<TimeInterval>] {
        utterances.flatMap { u -> [ClosedRange<TimeInterval>] in
            guard hasLabel(u.text) else { return [] }
            guard let words = u.words else { return guessedSpans(u) }
            return words.filter { hasLabel($0.text) }.map { span($0.start, $0.end) }
        }
    }

    /// Long enough for a card number with its date and code said slowly.
    static let guessWindow: TimeInterval = 16

    private static func guessedSpans(_ u: Utterance) -> [ClosedRange<TimeInterval>] {
        let length = max(0, u.end - u.start), count = Double(max(1, u.text.count))
        guard length > guessWindow else { return [span(u.start, u.end)] }
        return SensitiveKind.allCases.flatMap { kind in
            u.text.ranges(of: kind.label).map { r -> ClosedRange<TimeInterval> in
                let lo = Double(u.text.distance(from: u.text.startIndex, to: r.lowerBound)), hi = Double(u.text.distance(from: u.text.startIndex, to: r.upperBound))
                let middle = u.start + length * (lo + hi) / 2 / count
                let from = min(max(u.start, middle - guessWindow / 2), u.end - guessWindow)
                return span(from, from + guessWindow)
            }
        }
    }

    static func hasLabel(_ text: String) -> Bool { text.contains("[") && SensitiveKind.allCases.contains { text.contains($0.label) } }

    private static func span(_ start: TimeInterval, _ end: TimeInterval) -> ClosedRange<TimeInterval> {
        max(0, start - margin)...(max(start, end) + margin)
    }

    // MARK: AssemblyAI's labels

    /// What AssemblyAI's own filter is asked to hide, and the label it puts there.
    static let assemblyAIPolicies: [(policy: String, kind: SensitiveKind)] = [
        ("credit_card_number", .card), ("credit_card_expiration", .expiry), ("credit_card_cvv", .code),
        ("us_social_security_number", .socialSecurity), ("password", .password),
    ]

    static func ownLabels(_ text: String) -> String {
        guard text.contains("[") else { return text }
        return assemblyAIPolicies.reduce(text) { $0.replacingOccurrences(of: "[\($1.policy.uppercased())]", with: $1.kind.label) }
    }

    /// The words with Mossad's labels, and a row of one label as one word.
    static func ownLabels(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for w in words {
            let word = Word(text: ownLabels(w.text), start: w.start, end: w.end)
            if let last = out.last, let kind = SensitiveKind.allCases.first(where: { $0.label == last.text }), word.text.hasPrefix(kind.label) {
                out[out.count - 1] = Word(text: word.text, start: last.start, end: word.end)
            } else { out.append(word) }
        }
        return out
    }

    // MARK: Cards

    /// The lengths each network uses, by the first digits.
    static func isCardForm(_ d: String) -> Bool {
        func prefix(_ n: Int) -> Int { Int(d.prefix(n)) ?? -1 }
        let n = d.count
        guard (13...19).contains(n) else { return false }
        switch prefix(1) {
        case 4: return n == 13 || n == 16 || n == 19
        case 2: return n == 16 && (2221...2720).contains(prefix(4))
        case 5: return n == 16 && (51...55).contains(prefix(2))
        case 6: return (16...19).contains(n) && (prefix(4) == 6011 || prefix(2) == 65 || (644...649).contains(prefix(3)) || prefix(2) == 62)
        case 3:
            if prefix(2) == 34 || prefix(2) == 37 { return n == 15 }
            if (3528...3589).contains(prefix(4)) { return n == 16 }
            return n == 14 && (prefix(2) == 36 || prefix(2) == 38 || (300...305).contains(prefix(3)))
        default: return false
        }
    }

    static func passesCheckDigit(_ digits: String) -> Bool {
        var sum = 0
        for (i, c) in digits.reversed().enumerated() {
            guard let n = c.wholeNumberValue else { return false }
            let doubled = i % 2 == 1 ? n * 2 : n
            sum += doubled > 9 ? doubled - 9 : doubled
        }
        return sum % 10 == 0
    }

    // MARK: Keys

    enum Keys {
        static let block = regex(#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#)
        static let one = regex([
            #"\bsk-[A-Za-z0-9_-]{20,}"#, #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{16,}"#, #"\bgh[pousr]_[A-Za-z0-9]{30,}"#, #"\bgithub_pat_[A-Za-z0-9_]{40,}"#,
            #"\bglpat-[A-Za-z0-9_-]{20,}"#, #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, #"\bxox[abeprs]-[A-Za-z0-9-]{10,}"#, #"\bAIza[A-Za-z0-9_-]{35}"#,
            #"\bdp\.(?:st|pt|sa|ct|scim|audit)\.[A-Za-z0-9._-]{20,}"#, #"\bdapi[0-9a-f]{32}"#, #"\bshp(?:at|ca|pa|ss)_[0-9a-fA-F]{32}"#,
            #"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#,
        ].joined(separator: "|"))

        private static func regex(_ pattern: String) -> NSRegularExpression {
            // The patterns are fixed here, and the tests run each of them.
            try! NSRegularExpression(pattern: pattern)
        }
    }
}

// MARK: - The parts of a line

extension SensitiveNumbers {
    /// One word of a line, split at the spaces; a label is one word.
    struct Token {
        enum Role: Equatable {
            /// Digits that can be part of a longer number.
            case digits(String)
            /// "11/27".
            case monthYear
            /// A number that is surely something else: money, a time, a decimal, a share.
            case otherNumber
            case hidden(SensitiveKind)
            case filler, month, word
        }

        var range: Range<String.Index>
        /// The range without the marks around it: a label takes its place, and "." or "," stays.
        var core: Range<String.Index>
        var role: Role
        /// In small letters, with no marks, for the cue words.
        var key: String
        var start: TimeInterval
        var end: TimeInterval

        var digits: String? { if case .digits(let d) = role { d } else { nil } }
    }

    struct Line {
        var text: String
        var start: TimeInterval
        var end: TimeInterval
        var track: Track = .me
        var label = ""
        var tokens: [Token]

        init(text: String, start: TimeInterval, end: TimeInterval) {
            (self.text, self.start, self.end) = (text, start, end)
            tokens = Self.tokens(text, start: start, end: end, words: nil)
        }

        init(_ u: Utterance) {
            (text, start, end, track, label) = (u.text, u.start, u.end, u.track, u.speakerLabel)
            tokens = Self.tokens(u.text, start: u.start, end: u.end, words: u.words)
        }

        private static func tokens(_ text: String, start: TimeInterval, end: TimeInterval, words: [Word]?) -> [Token] {
            var ranges: [Range<String.Index>] = []
            var i = text.startIndex
            while i < text.endIndex {
                guard !text[i].isWhitespace else { i = text.index(after: i); continue }
                var j = i
                while j < text.endIndex, !text[j].isWhitespace {
                    // A label with its space is one word, as it is in the words of the line, also in "#[card number]".
                    let label = text[j] == "[" ? SensitiveKind.allCases.first { text[j...].hasPrefix($0.label) } : nil
                    let mark = text[j]
                    j = text.index(j, offsetBy: label?.label.count ?? 1)
                    // "SSN:078-05-1120" on a screen is a name and a number. Spoken words keep their own places.
                    if words == nil, j < text.endIndex, (":=|".contains(mark) && (text[j].isNumber || "\"'".contains(text[j])) && text[i..<j].contains(where: \.isLetter))
                        || (mark == "," && text[j] == "\"") { break }
                }
                ranges.append(i..<j)
                i = j
            }
            // Word times only when the words are the line's own; else the place in the line gives a time.
            let timed = words.flatMap { w in w.count == ranges.count && zip(w, ranges).allSatisfy { $0.text == text[$1] } ? w : nil }
            let step = ranges.isEmpty ? 0 : max(0, end - start) / Double(ranges.count)
            var read = ranges.map { Self.read(text, $0) }
            joinSpoken(&read)
            return ranges.enumerated().map { n, r in
                let (core, role, key) = read[n]
                return Token(range: r, core: core, role: role, key: key, start: timed?[n].start ?? start + step * Double(n),
                             end: timed?[n].end ?? start + step * Double(n + 1))
            }
        }

        private static let spoken = ["zero": "0", "oh": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
                                     "seven": "7", "eight": "8", "nine": "9"]
        private static let tens = ["ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16",
                                   "seventeen": "17", "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50",
                                   "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90"]

        /// "double one" is 1 1, "triple one" is 1 1 1, "twenty seven" is 2 7: the first word gets the digits that the
        /// next one does not have.
        private static func joinSpoken(_ read: inout [(core: Range<String.Index>, role: Token.Role, key: String)]) {
            for i in read.indices.dropLast() {
                guard case .digits(let next) = read[i + 1].role, next.count == 1 else { continue }
                switch read[i].key {
                case "double": read[i].role = .digits(next)
                case "triple": read[i].role = .digits(next + next)
                case "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety":
                    if next != "0", let ten = tens[read[i].key] { read[i].role = .digits(String(ten.prefix(1))) }
                default: break
                }
            }
        }

        private static let fillers: Set<String> = ["uh", "um", "er", "ah", "mm", "and", "then", "okay", "ok", "so", "dash", "space", "hyphen", "yeah"]
        /// What stands between the groups of one number, next to "-".
        private static let joints: Set<Character> = ["\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", ".", ",", "_", "\u{B7}"]

        /// The groups of a number such as "4111.1111.1111.1111" or "078–05–1120"; nil for "4,111", "11.5", "192.168.1.1".
        static func groups(_ c: some StringProtocol) -> [Int]? {
            guard c.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "-" || joints.contains($0) }) else { return nil }
            let sizes = c.split(omittingEmptySubsequences: false) { $0 == "-" || joints.contains($0) }.map(\.count)
            if !c.contains(where: joints.contains) { return sizes }
            return [[4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3], [3, 2, 4]].contains(sizes) || (sizes.count > 1 && sizes.allSatisfy { $0 == 4 }) ? sizes : nil
        }
        private static let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
                                                  "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]

        private static func read(_ text: String, _ r: Range<String.Index>) -> (core: Range<String.Index>, role: Token.Role, key: String) {
            let s = text[r]
            if s.contains("["), let (range, kind) = SensitiveKind.allCases.lazy.compactMap({ k in s.range(of: k.label).map { ($0, k) } }).first {
                return (range, .hidden(kind), "")
            }
            func isPart(_ c: Character) -> Bool { c.isLetter || c.isNumber }
            guard let first = s.firstIndex(where: isPart), let last = s.lastIndex(where: isPart) else { return (r, .filler, "") }
            let core = first..<text.index(after: last), c = text[core], key = c.lowercased()
            if let d = spoken[key] ?? tens[key] { return (core, .digits(d), key) }
            // "twenty-seven".
            let pair = key.split(separator: "-").map(String.init)
            if pair.count == 2, let ten = tens[pair[0]], ten.hasSuffix("0"), let one = spoken[pair[1]], one != "0" { return (core, .digits(String(ten.prefix(1)) + one), key) }
            if fillers.contains(key) { return (core, .filler, key) }
            if months.contains(key) { return (core, .month, key) }
            guard c.contains(where: \.isNumber) else { return (core, .word, key) }
            let before = text[r.lowerBound..<first], after = text[core.upperBound..<r.upperBound]
            // "#350" is an order; "#4111" can start a card.
            let isNumbered = before.contains("#") && c.filter(\.isNumber).count < 4
            if isNumbered || before.contains(where: { "$€£+".contains($0) }) || after.contains("%") { return (core, .otherNumber, key) }
            if groups(c) != nil { return (core, .digits(c.filter(\.isNumber)), key) }
            let halves = c.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if halves.count == 2, let month = Int(halves[0]), (1...12).contains(month), halves[1].count == 2 || halves[1].count == 4, Int(halves[1]) != nil {
                return (core, .monthYear, key)
            }
            return (core, .otherNumber, key)
        }

        func replacedText(_ hits: [Hit]) -> String {
            var out = text
            for h in hits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) { out.replaceSubrange(h.range, with: h.kind.label) }
            return out
        }

        func replaced(_ hits: [Hit], in u: Utterance) -> Utterance {
            var u = u
            u.text = replacedText(hits)
            guard let words = u.words else { return u }
            // Words that are not the line's own cannot be matched: without them the whole line is silenced.
            guard words.count == tokens.count, zip(words, tokens).allSatisfy({ $0.text == text[$1.range] }) else {
                u.words = nil
                return u
            }
            var out: [Word] = [], n = 0
            while n < tokens.count {
                let t = tokens[n]
                guard let hit = hits.first(where: { $0.range.overlaps(t.range) }) else { out.append(words[n]); n += 1; continue }
                var last = n
                while last + 1 < tokens.count, hit.range.overlaps(tokens[last + 1].range) { last += 1 }
                let before = text[t.range.lowerBound..<max(t.range.lowerBound, hit.range.lowerBound)]
                let after = text[min(hit.range.upperBound, tokens[last].range.upperBound)..<tokens[last].range.upperBound]
                out.append(Word(text: before + hit.kind.label + after, start: words[n].start, end: words[last].end))
                n = last + 1
            }
            u.words = out
            return u
        }
    }

    /// A part of one line to hide.
    struct Hit {
        var line: Int
        var range: Range<String.Index>
        var kind: SensitiveKind
    }
}

// MARK: - The search

extension SensitiveNumbers {
    struct Scan {
        /// A token by its line and its place in it.
        struct At: Hashable { var line: Int; var token: Int }

        var lines: [Line]
        /// On a screen a number does not go on in the next line, and a table's columns are not one number.
        let isText: Bool
        private(set) var hits: [Hit] = []
        private(set) var kinds: [SensitiveKind: Int] = [:]
        private var taken: Set<At> = []
        private var codes: Set<At> = []
        /// When each code was said: a code that was asked for and given is not asked for any more.
        private var codeTimes: [TimeInterval] = []
        /// When each card number was said, also one that was hidden before.
        private var cards: [(time: ClosedRange<TimeInterval>, voice: String)] = []
        /// When each expiry date was said: a date that was asked for and given is not asked for any more.
        private var expiries: [TimeInterval] = []

        init(lines: [Line], isText: Bool) {
            self.lines = lines
            self.isText = isText
        }

        private subscript(_ at: At) -> Token { lines[at.line].tokens[at.token] }

        mutating func run() {
            hideKeys()
            guard lines.contains(where: { $0.tokens.contains { $0.digits != nil || $0.role == .monthYear } }) else { return }
            for line in lines {
                for t in line.tokens {
                    if t.role == .hidden(.card) { cards.append((t.start...max(t.start, t.end), Self.voice(line))) }
                    if t.role == .hidden(.expiry) { expiries.append(t.start) }
                    if t.role == .hidden(.code) { codeTimes.append(t.start) }
                }
            }
            // By voice first; then by track, for a number whose halves got two voices.
            let voices = streams(Self.voice)
            let tracks = isText ? [] : streams { $0.track.rawValue }
            for s in voices + tracks { hideCards(s) }
            for s in voices + tracks { hideSocial(s) }
            if !isText {
                for s in voices {
                    hideBroken(s, .card, named: Self.speaksOfCard) { g in
                        let all = g.joined()
                        return SensitiveNumbers.isCardForm(all) && SensitiveNumbers.passesCheckDigit(all)
                    }
                    hideBroken(s, .socialSecurity, named: Self.speaksOfSocial) { $0.map(\.count) == [3, 2, 4] }
                }
            }
            for s in voices { hideNearCards(s) }
            for s in voices { hideNamedCodes(s, inSentences: false) }
            // After all the sure ones, so a question that has its answer takes no other number.
            for s in voices { hideNamedCodes(s, inSentences: true) }
        }

        // MARK: Reading

        private static func voice(_ l: Line) -> String { "\(l.track.rawValue):\(l.label)" }

        private func streams(_ key: (Line) -> String) -> [[At]] {
            let groups = Dictionary(grouping: lines.indices, by: { key(lines[$0]) })
            return groups.sorted { $0.key < $1.key }.map { _, ids in
                ids.sorted { (lines[$0].start, $0) < (lines[$1].start, $1) }.flatMap { i in lines[i].tokens.indices.map { At(line: i, token: $0) } }
            }
        }

        /// The stretches of digits in a stream, with only filler words between. Places in `stream`.
        private func runs(_ stream: [At]) -> [[Int]] {
            var out: [[Int]] = [], now: [Int] = []
            func close() { if !now.isEmpty { out.append(now); now = [] } }
            for i in stream.indices {
                let t = self[stream[i]]
                if taken.contains(stream[i]) { close(); continue }
                switch t.role {
                case .digits:
                    if let last = now.last {
                        let before = self[stream[last]]
                        if t.start - before.end > SensitiveNumbers.maxPause || (isText && stream[last].line != stream[i].line) { close() }
                    }
                    now.append(i)
                case .filler: break
                default: close()
                }
            }
            close()
            return out
        }

        private func digits(_ stream: [At], _ run: some Sequence<Int>) -> String { run.compactMap { self[stream[$0]].digits }.joined() }

        /// Whether one of the words was said in the `reach` seconds before this place or in its line, by anyone.
        private func isNamed(at: At, reach: TimeInterval, _ names: (Line) -> Bool) -> Bool {
            let time = self[at].start
            if names(lines[at.line]) { return true }
            return lines.contains { $0.start <= time && $0.end >= time - reach && names($0) }
        }

        private static func has(_ line: Line, _ first: Set<String>, then second: Set<String>? = nil) -> Bool {
            line.tokens.indices.contains { i in
                guard first.contains(line.tokens[i].key) else { return false }
                guard let second else { return true }
                return i + 1 < line.tokens.count && second.contains(line.tokens[i + 1].key)
            }
        }

        static func speaksOfCard(_ l: Line) -> Bool { has(l, ["card", "visa", "mastercard", "amex", "debit"]) || has(l, ["american"], then: ["express"]) }
        /// Where a line names the code of a card.
        static func codeCues(_ l: Line) -> [Int] {
            l.tokens.indices.filter { i in
                ["cvv", "cvc", "cvv2", "cvc2", "csc"].contains(l.tokens[i].key) || (l.tokens[i].key == "code" && i > 0 && l.tokens[i - 1].key == "security")
            }
        }
        /// After a card, fewer words name it: "the code", "the three digits on the back".
        static func nearCodeCues(_ l: Line) -> [Int] {
            l.tokens.indices.filter { ["code", "back"].contains(l.tokens[$0].key) } + codeCues(l)
        }
        static func speaksOfExpiry(_ l: Line) -> Bool { has(l, ["expires", "expiry", "expiration", "expire", "expiring", "exp"]) || has(l, ["good"], then: ["through", "thru", "until", "till"]) }
        static func speaksOfSocial(_ l: Line) -> Bool {
            has(l, ["ssn"]) || has(l, ["social"], then: ["security", "number"])
                || l.tokens.indices.dropFirst().contains { i in
                    l.tokens[i].key == "social" && ["my", "your", "his", "her", "their"].contains(l.tokens[i - 1].key)
                        && (i + 1 == l.tokens.count || !["media", "post", "posts", "team", "account", "accounts"].contains(l.tokens[i + 1].key))
                }
        }
        static func speaksOfLastFour(_ l: Line) -> Bool { has(l, ["last"], then: ["four", "4"]) }

        // MARK: Hiding

        private mutating func hideKeys() {
            for i in lines.indices {
                let text = lines[i].text
                for m in Keys.one.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(m.range, in: text) else { continue }
                    hits.append(Hit(line: i, range: range, kind: .key))
                    kinds[.key, default: 0] += 1
                    for t in lines[i].tokens.indices where lines[i].tokens[t].range.overlaps(range) { taken.insert(At(line: i, token: t)) }
                }
            }
        }

        /// Hides the tokens of `stream` from one place to another, with the fillers between; each line gets one label.
        private mutating func hide(_ stream: [At], _ from: Int, _ to: Int, _ kind: SensitiveKind) {
            let places = stream[from...to].filter { !taken.contains($0) }
            guard !places.isEmpty else { return }
            for (line, at) in Dictionary(grouping: places, by: \.line) {
                let ids = at.map(\.token)
                hits.append(Hit(line: line, range: lines[line].tokens[ids.min()!].core.lowerBound..<lines[line].tokens[ids.max()!].core.upperBound, kind: kind))
            }
            taken.formUnion(places)
            if kind == .code { codes.formUnion(places) }
            kinds[kind, default: 0] += 1
            let start = self[stream[from]].start
            if kind == .card { cards.append((start...max(start, self[stream[to]].end), Self.voice(lines[stream[from].line]))) }
            if kind == .expiry { expiries.append(start) }
            if kind == .code { codeTimes.append(start) }
        }

        private mutating func hideCards(_ stream: [At]) {
            for run in runs(stream) {
                var i = 0, found = false
                while i < run.count {
                    var all = "", end: Int?
                    for j in i..<run.count {
                        all += self[stream[run[j]]].digits ?? ""
                        guard all.count <= 19 else { break }
                        if SensitiveNumbers.isCardForm(all), SensitiveNumbers.passesCheckDigit(all), !isText || isGrouped(stream, run[i...j]) { end = j; break }
                    }
                    if let end {
                        hide(stream, run[i], run[end], .card)
                        found = true
                        i = end + 1
                    } else { i += 1 }
                }
                // One digit heard wrong: the check fails, but the talk is of a card. First the part with a card's form:
                // the date, the code, or an "oh" can stand next to it.
                if !found, isNamed(at: stream[run[0]], reach: SensitiveNumbers.cueReach, Self.speaksOfCard), let part = cardForm(stream, run) {
                    hide(stream, run[part.lowerBound], run[part.upperBound], .card)
                    found = true
                }
                let count = digits(stream, run).count
                if !found, (13...24).contains(count), let first = digits(stream, run).first, "3456".contains(first),
                   isNamed(at: stream[run[0]], reach: SensitiveNumbers.cueReach, Self.speaksOfCard) {
                    hide(stream, run[0], run[run.count - 1], .card)
                }
            }
        }

        /// The first groups in a row with the first digits and the length of a card.
        private func cardForm(_ stream: [At], _ run: [Int]) -> ClosedRange<Int>? {
            for i in run.indices {
                var all = "", ends: [Int: Int] = [:]
                for j in i..<run.count {
                    all += self[stream[run[j]]].digits ?? ""
                    guard all.count <= 19 else { break }
                    if SensitiveNumbers.isCardForm(all) { ends[all.count] = j }
                }
                if let end = [16, 15, 14, 19, 18, 17, 13].lazy.compactMap({ ends[$0] }).first { return i...end }
            }
            return nil
        }

        /// A number with other words in it: "4111 1111, did you get that? 1111 1111". Only when the talk is of one, and
        /// the digits are surely it.
        private mutating func hideBroken(_ stream: [At], _ kind: SensitiveKind, named: (Line) -> Bool, isWhole: ([String]) -> Bool) {
            let runs = runs(stream)
            var i = 0
            search: while i < runs.count {
                var groups: [String] = []
                for j in i..<runs.count {
                    if j > i {
                        let before = runs[j - 1].last!, next = runs[j][0]
                        let between = stream[(before + 1)..<next]
                        guard self[stream[next]].start - self[stream[before]].end <= SensitiveNumbers.maxPause,
                              between.allSatisfy({ !taken.contains($0) && self[$0].role != .otherNumber }), between.filter({ self[$0].role == .word }).count <= 6 else { break }
                    }
                    groups += runs[j].map { self[stream[$0]].digits ?? "" }
                    guard groups.reduce(0, { $0 + $1.count }) <= 19 else { break }
                    if j > i, isWhole(groups), isNamed(at: stream[runs[i][0]], reach: SensitiveNumbers.cueReach, named) {
                        for part in runs[i...j] { hide(stream, part[0], part[part.count - 1], kind) }
                        i = j + 1
                        continue search
                    }
                }
                i += 1
            }
        }

        /// A card on a screen is one piece, or stands in the groups that are printed on cards.
        private func isGrouped(_ stream: [At], _ run: ArraySlice<Int>) -> Bool {
            let sizes = run.map { self[stream[$0]].digits?.count ?? 0 }
            return sizes.count == 1 || [[4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3]].contains(sizes)
        }

        private mutating func hideSocial(_ stream: [At]) {
            for run in runs(stream) {
                let all = digits(stream, run)
                let written = run.first { i in
                    let t = self[stream[i]]
                    return Line.groups(lines[stream[i].line].text[t.core]) == [3, 2, 4] && Self.isSocialForm(all: t.digits ?? "")
                }
                if let written { hide(stream, written, written, .socialSecurity) }
                if all.count >= 9, isNamed(at: stream[run[0]], reach: SensitiveNumbers.cueReach, Self.speaksOfSocial) {
                    // Other digits can stand next to it ("okay, one second"), or the number again.
                    let sizes = run.map { self[stream[$0]].digits?.count ?? 0 }
                    var i = 0, found = written != nil
                    while i < run.count {
                        if let form = [[3, 2, 4], [9], [3, 6], [5, 4]].first(where: { Array(sizes[i...].prefix($0.count)) == $0 }) {
                            hide(stream, run[i], run[i + form.count - 1], .socialSecurity)
                            (i, found) = (i + form.count, true)
                        } else { i += 1 }
                    }
                    // Said digit by digit there are no groups: all of it goes.
                    if !found, all.count == 9 || (all.count <= 20 && sizes.allSatisfy { $0 <= 2 }) {
                        hide(stream, run[0], run[run.count - 1], .socialSecurity)
                    } else if !found, sizes != [3, 3, 4], sizes != [1, 3, 3, 4], let nine = place(of: 9, in: sizes) {
                        // "078 05 11 20, okay, one second".
                        hide(stream, run[nine.lowerBound], run[nine.upperBound], .socialSecurity)
                    }
                } else if isNamed(at: stream[run[0]], reach: 20, { Self.speaksOfSocial($0) && Self.speaksOfLastFour($0) }), let four = place(of: 4, in: run.map { self[stream[$0]].digits?.count ?? 0 }) {
                    hide(stream, run[four.lowerBound], run[four.upperBound], .socialSecurity)
                }
            }
        }

        /// The first groups in a row that have exactly `total` digits together.
        private func place(of total: Int, in sizes: [Int]) -> ClosedRange<Int>? {
            for i in sizes.indices {
                var count = 0
                for j in i..<sizes.count where count < total {
                    count += sizes[j]
                    if count == total { return i...j }
                }
            }
            return nil
        }

        private static func isSocialForm(all: String) -> Bool {
            all.count == 9 && !all.hasPrefix("000") && !all.hasPrefix("666") && !all.hasPrefix("9")
        }

        /// The card's echo on the other track, its expiry date, and its code. A code that nobody names must come right
        /// after the card or the date: other numbers are said in that minute too.
        private mutating func hideNearCards(_ stream: [At]) {
            guard !cards.isEmpty else { return }
            let cards = cards
            let voice = stream.first.map { Self.voice(lines[$0.line]) }
            func during(_ t: Token) -> Bool { cards.contains { $0.voice != voice && t.end >= $0.time.lowerBound - 2 && t.start <= $0.time.upperBound + 2 } }
            func after(_ t: Token) -> Bool {
                cards.contains { t.start >= $0.time.lowerBound && t.start <= $0.time.upperBound + SensitiveNumbers.afterCard }
            }
            /// The date was asked for in the last seconds, and not given yet.
            func asked(_ t: Token) -> Bool {
                lines.contains { l in
                    l.start <= t.start && l.end >= t.start - 10 && Self.speaksOfExpiry(l) && !expiries.contains { $0 >= l.start && $0 <= t.start }
                }
            }
            for i in stream.indices where self[stream[i]].role == .monthYear {
                let t = self[stream[i]]
                if after(t), asked(t) || Self.isCardYear(String(t.key.drop { $0 != "/" }.dropFirst())) { hide(stream, i, i, .expiry) }
            }
            for run in runs(stream) {
                let first = run[0], last = run[run.count - 1], t = self[stream[first]], all = digits(stream, run)
                guard after(t) || during(t) else { continue }
                // Also one group, with "got it" after it: the other side repeats the number as it is read.
                if !isText, all.count >= 4, during(t), during(self[stream[last]]) {
                    hide(stream, first, last, .card)
                    continue
                }
                guard after(t) else { continue }
                var i = 0, found = false
                while i < run.count {
                    let at = run[i], wasAsked = asked(self[stream[at]])
                    let month = at > 0 && self[stream[at - 1]].role == .month ? at - 1 : nil
                    if let month, let end = endOfYear(stream, run, i), wasAsked || isNext(stream, month, run[end]) {
                        hide(stream, month, run[end], .expiry)
                        (i, found) = (end + 1, true)
                    } else if let end = endOfDate(stream, run, i, asked: wasAsked), wasAsked || isNext(stream, at, run[end]) {
                        hide(stream, at, run[end], .expiry)
                        (i, found) = (end + 1, true)
                    } else if let end = endOfCode(stream, run, i), isNext(stream, at, run[end]) || answers(stream, at, run[end], Self.nearCodeCues) {
                        hide(stream, at, run[end], .code)
                        (i, found) = (end + 1, true)
                    } else { i += 1 }
                }
                // A date heard wrong, or an old one.
                if !found, (3...8).contains(all.count), asked(t), !(run.count == 1 && isYear(all)) { hide(stream, first, last, .expiry) }
            }
        }

        private func isYear(_ d: String) -> Bool { d.count == 4 && (d.hasPrefix("19") || d.hasPrefix("20")) }

        /// The years that a card can have on it, "27" or "2027".
        private static func isCardYear(_ d: String) -> Bool { d.wholeMatch(of: /(20)?(2[4-9]|3[0-9])/) != nil }

        /// The last place of a year that starts at `i` of the run.
        private func endOfYear(_ stream: [At], _ run: [Int], _ i: Int) -> Int? {
            var all = ""
            for j in i..<run.count {
                all += self[stream[run[j]]].digits ?? ""
                guard all.count <= 4 else { return nil }
                if Self.isCardYear(all) { return j }
            }
            return nil
        }

        /// The last place of a date that starts at `i` of the run: "11 27", "1 1 2 7", "8 2028", "1127".
        private func endOfDate(_ stream: [At], _ run: [Int], _ i: Int, asked: Bool) -> Int? {
            let first = self[stream[run[i]]].digits?.count ?? 0
            var all = ""
            for j in i..<run.count {
                let size = self[stream[run[j]]].digits?.count ?? 0
                all += self[stream[run[j]]].digits ?? ""
                guard all.count <= 6 else { return nil }
                guard all.wholeMatch(of: /(0?[1-9]|1[0-2])(20)?(2[4-9]|3[0-9])/) != nil else { continue }
                // "3 2 8" with no word for a date is a code; "8 28" and "8 2028" are dates.
                if all.count % 2 == 1, first != 1 || (size == 1 && !asked) { continue }
                return j
            }
            return nil
        }

        /// The last place of 3 or 4 digits that start at `i` of the run, in one piece or one by one.
        private func endOfCode(_ stream: [At], _ run: [Int], _ i: Int) -> Int? {
            var count = 0, end: Int?
            for j in i..<run.count {
                let d = self[stream[run[j]]].digits ?? ""
                if j == i, (3...4).contains(d.count) { return isYear(d) ? nil : j }
                guard d.count <= 2, count + d.count <= 4 else { break }
                count += d.count
                if count >= 3 { end = j }
            }
            return end
        }

        private static let closings: Set<String> = ["right", "correct", "thanks", "thank", "yes", "please", "perfect", "great", "is"]
        /// The small words of an answer: "that's going to be".
        private static let small: Set<String> = closings.union(["it", "it's", "it\u{2019}s", "that", "that's", "that\u{2019}s", "the", "going", "to", "be", "will", "would"])

        /// Whether this comes right after a hidden thing: with only fillers between, or soon after it in a line that
        /// says little else ("It's 123.", not "We have 350 chairs.").
        private func isNext(_ stream: [At], _ from: Int, _ to: Int) -> Bool {
            let t = self[stream[from]]
            var i = from - 1
            while i >= 0, !taken.contains(stream[i]), self[stream[i]].role == .filler { i -= 1 }
            if i >= 0, t.start - self[stream[i]].end <= SensitiveNumbers.maxPause {
                if taken.contains(stream[i]) { return true }
                if case .hidden = self[stream[i]].role { return true }
            }
            guard cards.contains(where: { t.start >= $0.time.lowerBound && t.start <= $0.time.upperBound + 20 }) || expiries.contains(where: { t.start >= $0 && t.start <= $0 + 20 })
            else { return false }
            let line = lines[stream[from].line], next = to + 1 < stream.count && stream[to + 1].line == stream[to].line ? self[stream[to + 1]] : nil
            if let next, next.role == .word, !Self.closings.contains(next.key) { return false }
            return line.tokens.filter { $0.role == .word && !Self.small.contains($0.key) }.count <= 2
        }

        /// Whether these digits are what a word such as "CVV" speaks of: a few words after it, right before "is the
        /// CVV", or a short line in the seconds after it was said.
        private func answers(_ stream: [At], _ from: Int, _ to: Int, _ cues: (Line) -> [Int]) -> Bool {
            let a = stream[from], b = stream[to], line = lines[a.line], own = cues(line)
            func between(_ cue: Int) -> Bool {
                let part = (cue + 1)..<a.token
                // A number that was hidden in between was the answer.
                return part.filter { line.tokens[$0].role == .word }.count <= 4
                    && !part.contains { codes.contains(At(line: a.line, token: $0)) || line.tokens[$0].role == .hidden(.code) }
            }
            if own.contains(where: { $0 < a.token && between($0) }) { return true }
            if a.line == b.line, b.token + 1 < line.tokens.count, ["is", "was", "as", "for"].contains(line.tokens[b.token + 1].key),
               own.contains(where: { $0 > b.token && $0 <= b.token + 5 }) { return true }
            guard line.tokens.filter({ $0.role == .word }).count <= 3 else { return false }
            let time = self[a].start
            return lines.indices.contains { $0 != a.line && lines[$0].start <= time && lines[$0].end >= time - 15 && !cues(lines[$0]).isEmpty }
        }

        /// The same for a whole sentence that ends with the digits: "Hold on, let me turn it over, I see 432." Only
        /// while the question has no answer yet.
        private func answersInSentence(_ stream: [At], _ from: Int, _ to: Int) -> Bool {
            let a = stream[from], b = stream[to], time = self[a].start, line = lines[a.line]
            guard !lines[b.line].tokens[(b.token + 1)...].contains(where: { $0.role == .word && !Self.closings.contains($0.key) }),
                  line.tokens.filter({ $0.role == .word }).count <= 12 else { return false }
            let nearCard = cards.contains { time >= $0.time.lowerBound && time <= $0.time.upperBound + SensitiveNumbers.afterCard }
            return lines.indices.contains { i in
                let l = lines[i]
                return i != a.line && l.start <= time && l.end >= time - 15 && !codeTimes.contains { $0 >= l.start && $0 <= time }
                    && !(nearCard ? Self.nearCodeCues(l) : Self.codeCues(l)).isEmpty
            }
        }

        private mutating func hideNamedCodes(_ stream: [At], inSentences: Bool) {
            for run in runs(stream) {
                for i in run.indices {
                    guard let end = endOfCode(stream, run, i),
                          inSentences ? answersInSentence(stream, run[i], run[end]) : answers(stream, run[i], run[end], Self.codeCues) else { continue }
                    hide(stream, run[i], run[end], .code)
                    break
                }
            }
        }
    }
}
