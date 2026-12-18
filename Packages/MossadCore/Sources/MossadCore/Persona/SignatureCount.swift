import Foundation

/// Up to four words in a row, by their numbers in `SignatureText`. 0 is no word.
struct SignatureGram: Hashable {
    var a: UInt32
    var b: UInt32 = 0
    var c: UInt32 = 0
    var d: UInt32 = 0

    var ids: [UInt32] { [a, b, c, d].filter { $0 != 0 } }

    init(_ tokens: [UInt32], at i: Int, words: Int) {
        a = tokens[i]
        if words > 1 { b = tokens[i + 1] }
        if words > 2 { c = tokens[i + 2] }
        if words > 3 { d = tokens[i + 3] }
    }

    init<S: Sequence>(_ ids: S) where S.Element == UInt32 {
        var it = ids.makeIterator()
        a = it.next() ?? 0
        b = it.next() ?? 0
        c = it.next() ?? 0
        d = it.next() ?? 0
    }
}

/// The count of the phrases. A phrase is said 6 times only when each shorter phrase inside it is, so the count
/// goes by length and looks at a longer phrase only where both of its shorter halves are said often enough: a
/// year of meetings never holds every run of four words in memory.
enum SignatureCount {
    struct Tally {
        var count = 0
        var meetings = 0
        var last = -1

        func counts(uses: Int, meetings least: Int) -> Bool { count >= uses && meetings >= least }
    }

    /// For each person of `counted`, the phrases they said `uses` times or more in `meetings` meetings or more,
    /// each with its count. One person at a time, so only one person's words are in memory.
    static func tallies(of text: SignatureText, counted: [Bool], maxWords: Int, uses: Int, meetings: Int) -> [[SignatureGram: Tally]] {
        var out = [[SignatureGram: Tally]](repeating: [:], count: counted.count)
        let tokens = text.tokens
        var lines = [[SignatureText.Line]](repeating: [], count: counted.count)
        for line in text.lines where line.person >= 0 && counted[line.person] { lines[line.person].append(line) }
        // For each word, whether the phrase of the length before starts there and is said often enough.
        var often = tokens.map { $0 != 0 }
        for (person, own) in lines.enumerated() where !own.isEmpty {
            for n in 1...maxWords {
                func starts(_ i: Int) -> Bool { often[i] && (n == 1 || often[i + 1]) }
                var level: [SignatureGram: Tally] = [:]
                for line in own {
                    for i in line.from..<line.to where starts(i) {
                        let gram = SignatureGram(tokens, at: i, words: n)
                        var tally = level[gram] ?? Tally()
                        tally.count += 1
                        if tally.last != line.record {
                            tally.meetings += 1
                            tally.last = line.record
                        }
                        level[gram] = tally
                    }
                }
                level = level.filter { $0.value.counts(uses: uses, meetings: meetings) }
                // In place: each word reads itself and the next word before it is written.
                for line in own {
                    for i in line.from..<line.to { often[i] = starts(i) && level[SignatureGram(tokens, at: i, words: n)] != nil }
                }
                out[person].merge(level) { a, _ in a }
                if level.isEmpty { break }
            }
        }
        return out
    }

    /// How often anybody said each of `grams`, in all lines. `grams` holds the start of each of its phrases too.
    static func totals(of text: SignatureText, grams: Set<SignatureGram>, maxWords: Int) -> [SignatureGram: Int] {
        var out = Dictionary(uniqueKeysWithValues: grams.map { ($0, 0) })
        let tokens = text.tokens
        for i in tokens.indices where tokens[i] != 0 {
            for n in 1...maxWords {
                // Each line ends on a 0, so a phrase never reads past the end.
                guard n == 1 || tokens[i + n - 1] != 0, let at = out.index(forKey: SignatureGram(tokens, at: i, words: n)) else { break }
                out.values[at] += 1
            }
        }
        return out
    }

    /// For each person, how often the other speakers said each of the person's phrases in the meetings where the
    /// person spoke. `said` holds the start of each of its phrases too.
    static func near(of text: SignatureText, said: [[SignatureGram: Tally]], maxWords: Int) -> [[SignatureGram: Int]] {
        var out = [[SignatureGram: Int]](repeating: [:], count: said.count)
        let tokens = text.tokens, lines = text.lines
        var from = 0
        while from < lines.count {
            var to = from
            var here: Set<Int> = []
            while to < lines.count, lines[to].record == lines[from].record {
                let p = lines[to].person
                if p >= 0, !said[p].isEmpty { here.insert(p) }
                to += 1
            }
            for line in lines[from..<to] {
                for p in here where p != line.person {
                    for i in line.from..<line.to where tokens[i] != 0 {
                        for n in 1...maxWords {
                            guard n == 1 || tokens[i + n - 1] != 0 else { break }
                            let gram = SignatureGram(tokens, at: i, words: n)
                            guard said[p][gram] != nil else { break }
                            out[p][gram, default: 0] += 1
                        }
                    }
                }
            }
            from = to
        }
        return out
    }

    /// Who says each word: up to 4 speakers for a word, which is enough to know that 3 others say it.
    struct Speakers {
        private var slots: [Int]
        private static let kept = 4

        init(of text: SignatureText) {
            slots = [Int](repeating: -1, count: text.words.count * Self.kept)
            for line in text.lines {
                for i in line.from..<line.to where text.tokens[i] != 0 {
                    let base = Int(text.tokens[i]) * Self.kept
                    for slot in base..<(base + Self.kept) {
                        if slots[slot] == line.voice { break }
                        if slots[slot] < 0 {
                            slots[slot] = line.voice
                            break
                        }
                    }
                }
            }
        }

        /// How many speakers besides `voice` say the word, up to 3.
        func others(saying word: UInt32, besides voice: Int) -> Int {
            let base = Int(word) * Self.kept
            return min(3, slots[base..<(base + Self.kept)].filter { $0 >= 0 && $0 != voice }.count)
        }
    }
}
