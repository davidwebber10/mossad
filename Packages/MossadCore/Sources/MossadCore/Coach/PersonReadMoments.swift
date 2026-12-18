import Foundation

extension PersonReadEvidence {
    /// The pack of one person. Nil for a person with no read call.
    public static func build(person: String, context c: Context, profile: CoachProfile, now: Date) -> PersonReadEvidence? {
        let person = c.saved.isEmpty ? person : c.saved.canonical(person)
        guard let read = c.read[person], !read.isEmpty else { return nil }
        let records = read.keys.compactMap { c.records[$0] }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let name = c.saved.name(of: person) ?? records.last.flatMap { r in read[r.id]?.sorted().first.flatMap { r.speakerNames[$0] } } ?? ""

        // Each series key gets a handle, the one with the most calls first.
        let keys = records.map { PersonaExtractor.seriesKey($0.title) }
        let order = Dictionary(grouping: keys, by: { $0 }).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
        let handle = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, "S\($0.offset + 1)") })
        var calls: [String: Call] = [:]
        for (i, r) in records.enumerated() {
            calls[r.id] = Call(id: r.id, handle: "C\(i + 1)", date: r.start, day: Context.day(r.start), series: keys[i], seriesHandle: handle[keys[i]] ?? "S0",
                               setting: PersonaExtractor.setting(r, owner: c.owner))
        }

        // A habit the owner said never to show is no habit here, and its moments are not sent for it.
        let all = c.personas[person].map { PersonaTraits.build($0, answers: c.answers) } ?? []
        let refused = Set(all.filter { $0.state == .rejected }.map { "\($0.dimension)|\($0.value)" })
        let traits = all.filter { $0.state != .rejected }
        let habits = traits.compactMap { t -> Habit? in
            let ids = Set(t.support.map(\.callID)).intersection(read.keys)
            guard !ids.isEmpty else { return nil }
            let against = Set(t.counter.map(\.callID)).intersection(read.keys).subtracting(ids)
            let settings = ids.compactMap { calls[$0]?.setting }
            return Habit(dimension: t.dimension, value: t.value, calls: ids.count, of: read.count, against: against.count, condition: t.condition,
                         oneOnOne: settings.filter { $0 == .oneOnOne }.count, group: settings.filter { $0 == .group }.count,
                         series: Set(ids.compactMap { calls[$0]?.series }).count, others: c.others(for: "\(t.dimension)|\(t.value)", without: person))
        }.sorted { ($0.calls, $1.key) > ($1.calls, $0.key) }

        var out = PersonReadEvidence(person: person, name: name, bar: c.bar(of: person), calls: records.compactMap { calls[$0.id] }, moments: [], exchanges: [], lines: [],
                                     habits: habits, talk: c.talkNumbers(of: person), confirmed: [], notTrue: [], earlier: nil, otherReads: [],
                                     tags: c.tags, titleWords: c.titleWords, names: c.names.subtracting([name]))
        let renames = Renames(name: name, context: c)
        out.moments = kept(person: person, read: read, calls: calls, habits: habits, refused: refused, renames: renames, context: c)
        (out.exchanges, out.lines) = exchanges(read: read, calls: calls, kept: out.moments, renames: renames, context: c, now: now)
        out.fill(from: profile, name: name, context: c)
        return out
    }

    /// The names of a call's people as handles, the way the persona step writes them, and also the whole name of
    /// each other saved person, who may be spoken of in a call they are not in.
    struct Renames {
        let name: String
        let context: Context

        func list(_ r: CallRecord, keys: Set<String>) -> [(String, String)] {
            var mine = Set(keys.compactMap { r.speakerNames[$0] })
            if !name.isEmpty { mine.insert(name) }
            var out: [(String, String)] = []
            for one in mine.sorted() {
                out += PersonaExtractor.renames(r, speakers: [PersonaExtractor.Speaker(person: "", name: one, handle: "P1", keys: keys)], owner: context.owner)
            }
            let have = Set(out.map { $0.0.lowercased() })
            for other in context.names where other.contains(" ") && !have.contains(other.lowercased()) && !mine.contains(other) { out.append((other, "Other")) }
            return out.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) }
        }

        /// A text of the memory (a fact, a rejected sentence, a read): the person and the owner as handles.
        func plain(_ text: String) -> String {
            var list: [(String, String)] = []
            for (whole, handle) in [(name, "P1"), (context.owner, "Owner")] where !whole.isEmpty {
                list.append((whole, handle))
                if let first = whole.split(whereSeparator: \.isWhitespace).first.map(String.init), first.count >= 2, first != whole { list.append((first, handle)) }
            }
            for other in context.names where other.contains(" ") && other != name { list.append((other, "Other")) }
            return PersonaExtractor.replaceNames(text, list.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) })
        }
    }

    static func who(_ u: Utterance, in r: CallRecord, keys: Set<String>, owner: String) -> String {
        keys.contains(u.speakerKey) ? "P1" : PersonaExtractor.ownerKeys(r, owner: owner).contains(u.speakerKey) ? "Owner" : "Other"
    }

    private static func cut(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(limit)) + " ..." : text }

    // MARK: The kept moments

    /// Every moment the persona step kept for the person in a read call, one for a line, 150 at most and then
    /// spread over the calls. Sent by habit, the most counted first, and by day inside a habit: the same move of
    /// the person stands beside itself in calls about other things.
    static func kept(person: String, read: [String: Set<String>], calls: [String: Call], habits: [Habit], refused: Set<String>, renames: Renames,
                     context c: Context) -> [Moment] {
        struct Found {
            var index: Int
            var utterance: Utterance
            var evidence: [PersonaEvidence]
        }
        var byCall: [String: [Int: Found]] = [:]
        for e in c.personas[person]?.evidence ?? [] where !refused.contains("\(e.dimension)|\(e.value)") {
            guard read[e.callID] != nil, let r = c.records[e.callID], let u = e.pointer.utterance(in: r, person: person, saved: c.saved),
                  let i = r.utterances.firstIndex(of: u) else { continue }
            byCall[e.callID, default: [:]][i, default: Found(index: i, utterance: u, evidence: [])].evidence.append(e)
        }
        // Inside a call: a line with a clear moment first, then the line with more habits, then the earlier one.
        var queues = byCall.mapValues { lines in
            lines.values.sorted { a, b in
                let ca = a.evidence.contains { $0.strength == .clear }, cb = b.evidence.contains { $0.strength == .clear }
                return (ca ? 0 : 1, -a.evidence.count, a.index) < (cb ? 0 : 1, -b.evidence.count, b.index)
            }
        }
        // The newest call first, so a full pack leans to the person of now.
        let order = queues.keys.sorted { ((calls[$0]?.date ?? .distantPast), $0) > ((calls[$1]?.date ?? .distantPast), $1) }
        var picked: [(call: String, found: Found)] = []
        var any = true
        while picked.count < maxMoments, any {
            any = false
            for id in order where picked.count < maxMoments {
                guard var q = queues[id], !q.isEmpty else { continue }
                picked.append((id, q.removeFirst()))
                queues[id] = q
                any = true
            }
        }
        let rank = Dictionary(habits.enumerated().map { ($0.element.key, $0.offset) }, uniquingKeysWith: { a, _ in a })
        func first(_ f: Found) -> Int { f.evidence.map { rank["\($0.dimension)|\($0.value)"] ?? Int.max }.min() ?? Int.max }
        let sorted = picked.sorted { a, b in
            (first(a.found), calls[a.call]?.date ?? .distantPast, a.call, a.found.index) < (first(b.found), calls[b.call]?.date ?? .distantPast, b.call, b.found.index)
        }
        return sorted.enumerated().compactMap { n, p in
            guard let r = c.records[p.call], let call = calls[p.call], let keys = read[p.call] else { return nil }
            let names = renames.list(r, keys: keys), i = p.found.index
            func line(_ j: Int) -> Line? {
                guard r.utterances.indices.contains(j) else { return nil }
                return Line(who: who(r.utterances[j], in: r, keys: keys, owner: c.owner), text: PersonaExtractor.replaceNames(cut(r.utterances[j].text, contextCharacters), names))
            }
            let counted = p.found.evidence.sorted { (rank["\($0.dimension)|\($0.value)"] ?? Int.max, $0.value) < (rank["\($1.dimension)|\($1.value)"] ?? Int.max, $1.value) }
            var seen: Set<String> = []
            return Moment(id: "M\(n + 1)", pointer: PersonaPointer(callID: p.call, utterance: p.found.utterance), call: call,
                          text: PersonaExtractor.replaceNames(cut(p.found.utterance.text, lineCharacters), names), before: line(i - 1), after: line(i + 1),
                          habits: counted.filter { seen.insert("\($0.dimension)|\($0.value)").inserted }.map { Counted(dimension: $0.dimension, value: $0.value, strength: $0.strength) },
                          role: p.found.evidence.compactMap(\.role).first)
        }
    }

    // MARK: The exchanges

    static let reasonWords = ["because", "so that", "which means", "the reason", "unless", "depends", "if we", "if you", "if it", "i think", "i'd rather",
                              "i would rather", "instead", "my concern", "my worry", "rather than", "trade", "on the other hand", " but ", "however",
                              "what would", "why ", "assum", "what i need", "before i", "before we", "otherwise", "the question is"]

    /// How much a long line of the person shows reasoning: its length up to a point (a long report is topic talk),
    /// the words of reasoning in it, and whether it answers somebody.
    static func reasoning(_ text: String, after previous: Utterance?, isOwn: Bool) -> Int {
        let words = text.split(whereSeparator: \.isWhitespace).count
        let lower = " " + text.lowercased() + " "
        var score = min(words, 60) + 12 * min(5, reasonWords.filter(lower.contains).count)
        if let p = previous, !isOwn {
            let before = p.text.lowercased()
            if before.contains("?") || PersonaExtractor.askWords.contains(where: before.contains) { score += 25 }
        }
        return score
    }

    /// From the 10 calls of the last 12 months in which the person spoke most: the person's lines of 25 words or
    /// more where reasoning shows most, each with 2 lines before and after, the calls in turns, within 30,000
    /// characters. Each line of the person in them can be cited.
    static func exchanges(read: [String: Set<String>], calls: [String: Call], kept: [Moment], renames: Renames, context c: Context, now: Date) -> ([Exchange], [Moment]) {
        func words(_ u: Utterance) -> Int { u.text.split(whereSeparator: \.isWhitespace).count }
        let recent = read.keys.compactMap { c.records[$0] }.filter { now.timeIntervalSince($0.start) <= exchangeDays * 86_400 }
        let spoken = recent.map { r -> (record: CallRecord, words: Int) in
            let keys = read[r.id] ?? []
            return (r, r.utterances.filter { keys.contains($0.speakerKey) }.reduce(0) { $0 + words($1) })
        }.sorted { ($0.words, $0.record.id) > ($1.words, $1.record.id) }.prefix(exchangeCalls)

        var queues: [(record: CallRecord, turns: [Int])] = spoken.map { entry in
            let r = entry.record, keys = read[r.id] ?? []
            let scored = r.utterances.indices.filter { keys.contains(r.utterances[$0].speakerKey) && words(r.utterances[$0]) >= exchangeWords }.map { i in
                (i, reasoning(r.utterances[i].text, after: i > 0 ? r.utterances[i - 1] : nil, isOwn: i > 0 && keys.contains(r.utterances[i - 1].speakerKey)))
            }
            return (r, scored.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }.map(\.0))
        }
        var included: [String: Set<Int>] = [:], size = 0, any = true
        func cost(_ r: CallRecord, _ i: Int, _ keys: Set<String>) -> Int {
            min(r.utterances[i].text.count, keys.contains(r.utterances[i].speakerKey) ? turnCharacters : contextCharacters) + 12
        }
        while any {
            any = false
            for q in queues.indices where !queues[q].turns.isEmpty {
                let r = queues[q].record, keys = read[r.id] ?? [], i = queues[q].turns.removeFirst()
                let window = (max(0, i - 2)...min(r.utterances.count - 1, i + 2)).filter { !(included[r.id]?.contains($0) ?? false) }
                let add = window.reduce(0) { $0 + cost(r, $1, keys) }
                // A window that does not fit ends that call: its lesser turns are longer no less often.
                guard size + add <= exchangeCharacters else { queues[q].turns = []; continue }
                included[r.id, default: []].formUnion(window)
                size += add
                any = true
            }
        }

        let known = Dictionary(kept.map { ("\($0.pointer.callID)|\($0.pointer.at)|\($0.pointer.line)", $0.id) }, uniquingKeysWith: { a, _ in a })
        var next = kept.count + 1
        var out: [Exchange] = [], lines: [Moment] = []
        for r in included.keys.compactMap({ c.records[$0] }).sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            guard let call = calls[r.id], let keys = read[r.id], let indices = included[r.id]?.sorted() else { continue }
            let names = renames.list(r, keys: keys)
            func text(_ j: Int, _ limit: Int) -> String { PersonaExtractor.replaceNames(cut(r.utterances[j].text, limit), names) }
            var shown: [ExchangeLine?] = []
            for (n, i) in indices.enumerated() {
                if n > 0, indices[n - 1] != i - 1 { shown.append(nil) }
                let u = r.utterances[i]
                guard keys.contains(u.speakerKey) else {
                    shown.append(ExchangeLine(who: who(u, in: r, keys: keys, owner: c.owner), text: text(i, contextCharacters), moment: nil))
                    continue
                }
                let pointer = PersonaPointer(callID: r.id, utterance: u)
                var id = known["\(pointer.callID)|\(pointer.at)|\(pointer.line)"]
                if id == nil {
                    id = "M\(next)"
                    next += 1
                    func line(_ j: Int) -> Line? {
                        r.utterances.indices.contains(j) ? Line(who: who(r.utterances[j], in: r, keys: keys, owner: c.owner), text: text(j, contextCharacters)) : nil
                    }
                    lines.append(Moment(id: id ?? "", pointer: pointer, call: call, text: text(i, turnCharacters), before: line(i - 1), after: line(i + 1), habits: [], role: nil))
                }
                shown.append(ExchangeLine(who: "P1", text: text(i, turnCharacters), moment: id))
            }
            out.append(Exchange(call: call, lines: shown))
        }
        return (out, lines)
    }

    // MARK: The memory

    /// What the owner confirmed, what the owner said is not true, the earlier read, and the other people's reads.
    mutating func fill(from profile: CoachProfile, name: String, context c: Context) {
        let renames = Renames(name: name, context: c)
        let first = name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name
        var yes = profile.learnings(about: person, people: c.saved).map(\.text)
        yes += profile.answers.filter { $0.traitID != nil && $0.verdict == .yes && $0.person.map(c.saved.canonical) == person }.map(\.text)
        var no = PersonaRunner.rejected(person, profile: profile, first: first)
        no += profile.questions.filter { $0.status == .rejected && $0.person.map(c.saved.canonical) == person }.map(\.statement)
        no += profile.readRejections(of: person, name: name, people: c.saved)
        func unique(_ texts: [String]) -> [String] {
            var seen: Set<String> = []
            return texts.compactMap(\.nonBlank).map(renames.plain).filter { seen.insert($0.lowercased()).inserted }
        }
        confirmed = unique(yes)
        notTrue = unique(no)

        let own = profile.note(on: name, people: c.saved)
        if let brief = own?.value.brief, (brief.style ?? 1) >= PersonBrief.currentStyle, brief.shows(ofOwner: false) {
            earlier = brief.sections.flatMap(\.points).map { "- " + renames.plain($0.text) }.joined(separator: "\n").nonBlank
        }
        otherReads = profile.people.sorted { $0.key < $1.key }.compactMap { key, note -> [String]? in
            guard key != own?.key, let brief = note.brief, (brief.style ?? 1) >= PersonBrief.currentStyle, !c.saved.isOwner(name: key), key != c.owner else { return nil }
            let theirs = key.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? key
            let texts = ([brief.headline] + brief.sections.flatMap(\.points).map(\.text)).compactMap(\.nonBlank)
                .map { PersonaExtractor.replaceNames($0, [(key, "P1"), (theirs, "P1")]) }
            return texts.isEmpty ? nil : texts
        }
    }
}
