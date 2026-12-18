import Foundation

extension PersonReadEvidence {
    /// The pack of one person: the newest read calls whole, up to the budget. Nil for a person with no read call.
    /// `gone`: the calls that left this profile since the context was made (a Delete, a move): nothing of them is
    /// in the pack, and no habit counts them.
    public static func build(person: String, context c: Context, profile: CoachProfile, budget: Int = packCharacters, gone: Set<String> = []) -> PersonReadEvidence? {
        let person = c.saved.isEmpty ? person : c.saved.canonical(person)
        guard let read = c.read[person]?.filter({ !gone.contains($0.key) }), !read.isEmpty else { return nil }
        let records = read.keys.compactMap { c.records[$0] }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let name = c.saved.name(of: person) ?? records.last.flatMap { r in read[r.id]?.sorted().first.flatMap { r.speakerNames[$0] } } ?? ""

        // Each series key gets a handle, the one with the most calls first.
        let keys = records.map { PersonaExtractor.seriesKey($0.title) }
        let order = Dictionary(grouping: keys, by: { $0 }).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
        let handle = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, "S\($0.offset + 1)") })
        var calls: [String: Call] = [:]
        for (i, r) in records.enumerated() {
            calls[r.id] = Call(id: r.id, handle: "C\(i + 1)", date: r.start, day: Context.day(r.start), series: keys[i], seriesHandle: handle[keys[i]] ?? "S0",
                               setting: PersonaExtractor.setting(r, owner: c.owner), people: Set(r.utterances.map { r.speakerNames[$0.speakerKey] ?? $0.speakerKey }).count)
        }

        let renames = Renames(name: name, context: c)
        var conversations: [Conversation] = [], table: [String: Moment] = [:], ids: [PersonaPointer: String] = [:], size = 0, left = 0
        for (n, r) in records.reversed().enumerated() {
            guard let call = calls[r.id], let own = read[r.id], let made = conversation(of: r, call: call, keys: own, renames: renames, owner: c.owner) else { continue }
            // The older calls are not made at all once one does not fit: a long history costs no time.
            guard size + made.conversation.characters <= budget else {
                left = records.count - n
                break
            }
            size += made.conversation.characters
            conversations.append(made.conversation)
            for m in made.moments {
                table[m.id] = m
                ids[m.pointer] = m.id
            }
        }

        // A habit the owner said never to show is no habit here. Each habit names the lines that were counted for it.
        let all = c.personas[person].map { PersonaTraits.build($0, answers: c.answers) } ?? []
        var counted: [String: [(date: Date, id: String)]] = [:]
        for e in c.personas[person]?.evidence ?? [] {
            guard read[e.callID] != nil, let r = c.records[e.callID], let u = e.pointer.utterance(in: r, person: person, saved: c.saved),
                  let id = ids[PersonaPointer(callID: r.id, utterance: u)] else { continue }
            counted["\(e.dimension)|\(e.value)", default: []].append((e.date, id))
        }
        let habits = all.filter { $0.state != .rejected }.compactMap { t -> Habit? in
            let support = Set(t.support.map(\.callID)).intersection(read.keys)
            guard !support.isEmpty else { return nil }
            let against = Set(t.counter.map(\.callID)).intersection(read.keys).subtracting(support)
            let settings = support.compactMap { calls[$0]?.setting }
            var seen: Set<String> = []
            let lines = (counted["\(t.dimension)|\(t.value)"] ?? []).sorted { ($0.date, $0.id) > ($1.date, $1.id) }.map(\.id).filter { seen.insert($0).inserted }
            return Habit(dimension: t.dimension, value: t.value, calls: support.count, of: read.count, against: against.count, condition: t.condition,
                         oneOnOne: settings.filter { $0 == .oneOnOne }.count, group: settings.filter { $0 == .group }.count,
                         series: Set(support.compactMap { calls[$0]?.series }).count, others: c.others(for: "\(t.dimension)|\(t.value)", without: person),
                         lines: Array(lines.prefix(habitLines)))
        }.sorted { ($0.calls, $1.key) > ($1.calls, $0.key) }

        var out = PersonReadEvidence(person: person, name: name, bar: c.bar(of: person), calls: records.compactMap { calls[$0.id] }, conversations: conversations,
                                     table: table, habits: habits, talk: c.talkNumbers(of: person), confirmed: [], notTrue: [], earlier: nil,
                                     names: c.names.subtracting([name]))
        out.left = left
        out.fill(from: profile, name: name, context: c)
        return out
    }

    // MARK: One call

    /// A long line of another person: its start and its end.
    static func shortened(_ text: String) -> String {
        guard text.count > otherCharacters else { return text }
        return String(text.prefix(otherHead)) + " [...] " + String(text.suffix(otherCharacters - otherHead))
    }

    /// The lines of a call that the writer reads: all of a 1:1; of a group, each line of the person with the lines
    /// before and after it. Each line of the person is whole and has its id. Nil when the person says nothing.
    static func conversation(of r: CallRecord, call: Call, keys: Set<String>, renames: Renames, owner: String) -> (conversation: Conversation, moments: [Moment])? {
        let lines = r.utterances.filter { $0.text.nonBlank != nil }
        let own = lines.indices.filter { keys.contains(lines[$0].speakerKey) }
        guard !own.isEmpty else { return nil }
        var shown = Set(lines.indices)
        if call.setting != .oneOnOne {
            shown = []
            for i in own { shown.formUnion(max(0, i - linesBefore)...min(lines.count - 1, i + linesAfter)) }
        }

        // The other people of the call, in the order they first speak. One of them needs no number.
        let mine = PersonaExtractor.ownerKeys(r, owner: owner)
        var others: [String: String] = [:], order: [String] = []
        for u in lines where !keys.contains(u.speakerKey) && !mine.contains(u.speakerKey) {
            let voice = r.speakerNames[u.speakerKey] ?? u.speakerKey
            if others[voice] == nil {
                order.append(voice)
                others[voice] = "Other \(order.count)"
            }
        }
        if order.count == 1 { others[order[0]] = "Other" }
        let names = Replacer(renames.list(r, keys: keys, others: others))

        var out: [Line?] = [], moments: [Moment] = [], count = 0, last: Int?
        for (i, u) in lines.enumerated() {
            let isOwn = keys.contains(u.speakerKey)
            if isOwn { count += 1 }
            guard shown.contains(i) else { continue }
            if let last, last != i - 1 { out.append(nil) }
            last = i
            if isOwn {
                let id = "\(call.handle)L\(count)"
                moments.append(Moment(id: id, pointer: PersonaPointer(callID: r.id, utterance: u), call: call))
                out.append(Line(who: "P1", text: names.apply(u.text), id: id))
            } else {
                let who = mine.contains(u.speakerKey) ? "Owner" : others[r.speakerNames[u.speakerKey] ?? u.speakerKey] ?? "Other"
                out.append(Line(who: who, text: names.apply(shortened(u.text)), id: nil))
            }
        }
        var conversation = Conversation(call: call, lines: out, characters: 0)
        conversation.characters = PersonReadPrompt.conversationText(conversation).count + 2
        return (conversation, moments)
    }

    // MARK: Names

    /// The names of a call's people as handles, the way the persona step writes them, and also the whole name of
    /// each other saved person, who may be spoken of in a call they are not in.
    struct Renames {
        let name: String
        let context: Context
        /// The subject is the owner (`OwnerPortraitWriter`): the owner's name is the subject's alone, so the owner's
        /// first name has one handle and is replaced too.
        var ofOwner = false

        /// `others`: the handle of each other voice of the call. Only the names that the call's words hold.
        func list(_ r: CallRecord, keys: Set<String>, others: [String: String] = [:]) -> [(String, String)] {
            var mine = Set(keys.compactMap { r.speakerNames[$0] })
            if !name.isEmpty { mine.insert(name) }
            var out: [(String, String)] = []
            for one in mine.sorted() {
                out += PersonaExtractor.renames(r, speakers: [PersonaExtractor.Speaker(person: "", name: one, handle: ofOwner ? "Owner" : "P1", keys: keys)],
                                                owner: ofOwner ? "" : context.owner)
            }
            let have = Set(out.map { $0.0.lowercased() })
            for other in context.names where other.contains(" ") && !have.contains(other.lowercased()) && !mine.contains(other) { out.append((other, "Other")) }
            // A person of the call has the handle of their own lines; a first name only when one of them has it.
            out = out.map { entry in
                guard entry.1 == "Other" else { return entry }
                if let own = others[entry.0] { return (entry.0, own) }
                let firsts = others.filter { $0.key.split(whereSeparator: \.isWhitespace).first.map(String.init) == entry.0 }
                return (entry.0, firsts.count == 1 ? firsts.first?.value ?? entry.1 : entry.1)
            }
            let words = r.utterances.map(\.text).joined(separator: "\n").lowercased()
            return out.filter { words.contains($0.0.lowercased()) }.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) }
        }

        /// A text of the memory (a fact, a rejected sentence, a read): the person and the owner as handles.
        func plain(_ text: String) -> String {
            var list: [(String, String)] = []
            for (whole, handle) in [(name, "P1"), (context.owner, "Owner")] where !whole.isEmpty {
                list.append((whole, handle))
                let first = PersonNames.first(whole)
                if first.count >= 2, first != whole { list.append((first, handle)) }
            }
            for other in context.names where other.contains(" ") && other != name { list.append((other, "Other")) }
            return PersonaExtractor.replaceNames(text, list.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) })
        }
    }

    /// The names of one call in one pattern, so each line of a long call is read once. It gives what
    /// `PersonaExtractor.replaceNames` gives: a whole name in any case, a single word only with its capital, and the
    /// longer name first.
    struct Replacer {
        private let pattern: NSRegularExpression?
        private var whole: [String: String] = [:]
        private var words: [String: String] = [:]

        init(_ names: [(String, String)]) {
            let sorted = names.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) }
            for (name, handle) in sorted {
                if name.contains(" ") {
                    if whole[name.lowercased()] == nil { whole[name.lowercased()] = handle }
                } else if words[name] == nil {
                    words[name] = handle
                }
            }
            let parts = sorted.map { $0.0.contains(" ") ? "(?i:" + NSRegularExpression.escapedPattern(for: $0.0) + ")" : NSRegularExpression.escapedPattern(for: $0.0) }
            pattern = parts.isEmpty ? nil : try? NSRegularExpression(pattern: "\\b(?:" + parts.joined(separator: "|") + ")\\b")
        }

        func apply(_ text: String) -> String {
            guard let pattern else { return text }
            let all = text as NSString
            let found = pattern.matches(in: text, range: NSRange(location: 0, length: all.length))
            guard !found.isEmpty else { return text }
            var out = "", at = 0
            for match in found {
                let name = all.substring(with: match.range)
                out += all.substring(with: NSRange(location: at, length: match.range.location - at))
                out += words[name] ?? whole[name.lowercased()] ?? name
                at = match.range.location + match.range.length
            }
            return out + all.substring(from: at)
        }
    }

    // MARK: The memory

    /// What the owner confirmed, what the owner said is not true, and the earlier read.
    mutating func fill(from profile: CoachProfile, name: String, context c: Context) {
        let renames = Renames(name: name, context: c)
        let first = PersonNames.first(name)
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
            earlier = ([brief.headline] + brief.sections.flatMap(\.points).map(\.text)).compactMap(\.nonBlank).map { "- " + renames.plain($0) }
                .joined(separator: "\n").nonBlank
        }
    }
}
