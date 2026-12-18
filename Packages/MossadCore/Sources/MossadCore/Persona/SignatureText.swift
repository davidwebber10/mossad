import Foundation

/// The lines of the meetings as numbers: each word once in `words`, each line as the numbers of its words, with a
/// 0 where no phrase may pass. A 0 stands for punctuation, a number, a filler, a hidden-number label, and a
/// name. Numbers in place of text keep a year of meetings small and the count quick.
struct SignatureText {
    struct Line {
        /// The place of the person in the caller's list, or -1 for a line that is nobody's.
        var person: Int
        /// The speaker among all speakers of all meetings.
        var voice: Int
        var record: Int
        var from: Int
        var to: Int
    }

    private(set) var words: [String] = [""]
    private(set) var tokens: [UInt32] = []
    private(set) var lines: [Line] = []

    private let names: Set<String>
    private var ids: [String: UInt32] = [:]
    /// How often a word stands inside a sentence with a capital, and without one.
    private var proper: [Int32] = [0]
    private var plain: [Int32] = [0]
    /// The words whose capital says nothing (the first word of a sentence), decided by `finish`.
    private var open: [Int] = []

    /// `names`: lowercased words of the names of people and companies.
    init(names: Set<String>) { self.names = names }

    enum Piece: Equatable {
        case word(String, capital: Bool, first: Bool)
        case number
        case stop
    }

    // MARK: Reading

    /// The lines of one meeting. Gives the words spoken in each line.
    mutating func add(_ texts: [String], people: [Int], voices: [Int], record: Int) -> [Int] {
        let pieces = texts.map(Self.pieces)
        let cased = Self.hasCapitals(pieces)
        var spoken: [Int] = []
        spoken.reserveCapacity(texts.count)
        for (index, line) in pieces.enumerated() {
            let from = tokens.count
            var count = 0
            var filler = false
            for (at, piece) in line.enumerated() {
                switch piece {
                case .stop: tokens.append(0)
                case .number:
                    count += 1
                    tokens.append(0)
                case .word(let word, let capital, let first):
                    count += 1
                    // "you know" and "I mean" are two words of the line and no words of a phrase.
                    let second = filler
                    filler = false
                    if !second, at + 1 < line.count, case .word(let next, _, _) = line[at + 1] { filler = SignatureWords.isFiller(word, next) }
                    let token = second || filler ? 0 : token(word, capital: capital, first: first, cased: cased)
                    tokens.append(token)
                }
            }
            lines.append(Line(person: people[index], voice: voices[index], record: record, from: from, to: tokens.count))
            tokens.append(0)
            spoken.append(count)
        }
        return spoken
    }

    private mutating func token(_ word: String, capital: Bool, first: Bool, cased: Bool) -> UInt32 {
        if SignatureWords.sounds.contains(word) { return 0 }
        // "Ana's" is Ana's with or without a capital.
        if word.hasSuffix("'s"), names.contains(String(word.dropLast(2))) { return 0 }
        let named = names.contains(word)
        // Capitals that say nothing (a transcript in lowercase, or in title case): a name word is always the name.
        guard cased else { return named ? 0 : id(of: word) }
        let id = id(of: word)
        if SignatureWords.selfWords.contains(word) { return id }
        if capital, !first || named {
            if !first { proper[Int(id)] += 1 }
            return 0
        }
        if !capital { plain[Int(id)] += 1 }
        if capital || named { open.append(tokens.count) }
        return id
    }

    /// After the last meeting: a first word of a sentence is a name where the transcripts write the word with a
    /// capital more often than without. A name word with no capital needs the proof the other way: "park" is a
    /// word only where the lines say "let's park that" more often than "Lee Park".
    mutating func finish() {
        for at in open {
            let id = Int(tokens[at])
            let name = names.contains(words[id]) ? plain[id] <= proper[id] : proper[id] > plain[id]
            if name { tokens[at] = 0 }
        }
        open = []
    }

    private mutating func id(of word: String) -> UInt32 {
        if let id = ids[word] { return id }
        let id = UInt32(words.count)
        ids[word] = id
        words.append(word)
        proper.append(0)
        plain.append(0)
        return id
    }

    /// A transcript whose capitals mark names: it has capitals, and inside its sentences they are the fewer.
    private static func hasCapitals(_ lines: [[Piece]]) -> Bool {
        var any = false, inside = 0, capitals = 0
        for line in lines {
            for case .word(let word, let capital, let first) in line {
                if capital { any = true }
                guard !first, !SignatureWords.selfWords.contains(word) else { continue }
                inside += 1
                if capital { capitals += 1 }
            }
        }
        return any && (inside < 20 || capitals * 10 <= inside * 3)
    }

    // MARK: Words

    /// The words of a text in lowercase, for a name or a topic tag.
    static func plainWords(_ text: String) -> [String] {
        pieces(text).compactMap { if case .word(let word, _, _) = $0 { word } else { nil } }
    }

    /// One line as words and stops. A hyphen inside a word is a space ("follow-up" is "follow up"), an apostrophe
    /// stays, and every other mark is a stop, so no phrase passes a comma or the end of a sentence.
    static func pieces(_ line: String) -> [Piece] {
        var text = line
        if text.contains("[") {
            for kind in SensitiveKind.allCases { text = text.replacingOccurrences(of: kind.label, with: " | ", options: .caseInsensitive) }
        }
        var out: [Piece] = []
        var bytes: [UInt8] = []
        var capital = false, number = false, first = true

        func endWord() {
            while bytes.last == 0x27 { bytes.removeLast() }
            guard !bytes.isEmpty else { return }
            out.append(number ? .number : .word(String(decoding: bytes, as: UTF8.self), capital: capital, first: first))
            bytes.removeAll(keepingCapacity: true)
            (capital, number, first) = (false, false, false)
        }
        func stop(sentence: Bool) {
            endWord()
            if out.last != .stop { out.append(.stop) }
            if sentence { first = true }
        }
        func letter(_ lower: String.UTF8View, upper: Bool) {
            if bytes.isEmpty { capital = upper }
            bytes.append(contentsOf: lower)
        }

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v < 128 {
                let byte = UInt8(v)
                switch byte {
                case 0x61...0x7A:
                    if bytes.isEmpty { capital = false }
                    bytes.append(byte)
                case 0x41...0x5A:
                    if bytes.isEmpty { capital = true }
                    bytes.append(byte | 0x20)
                case 0x30...0x39:
                    number = true
                    bytes.append(byte)
                case 0x27: if !bytes.isEmpty { bytes.append(byte) }
                case 0x2D: if bytes.isEmpty { stop(sentence: false) } else { endWord() }
                case 0x20, 0x09, 0x0A, 0x0D: endWord()
                case 0x2C, 0x3B: stop(sentence: false)
                default: stop(sentence: true)
                }
                continue
            }
            switch v {
            case 0x2018, 0x2019, 0x02BC: if !bytes.isEmpty { bytes.append(0x27) }
            case 0x2010, 0x2011: if bytes.isEmpty { stop(sentence: false) } else { endWord() }
            case 0x2013, 0x2014: stop(sentence: false)
            default:
                let p = scalar.properties
                if p.isAlphabetic { letter(String(scalar).lowercased().utf8, upper: p.isUppercase) }
                else if p.numericType != nil {
                    number = true
                    bytes.append(contentsOf: String(scalar).utf8)
                } else if p.isWhitespace { endWord() }
                else { stop(sentence: true) }
            }
        }
        endWord()
        return out
    }
}
