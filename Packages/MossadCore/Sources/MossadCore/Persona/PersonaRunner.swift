import Foundation

/// Runs the persona step over the calls that are due: one small request for each call, oldest first, then for each
/// person the sentences that are due and the archetype. A crash before a save loses nothing: the call is due again.
/// It never runs while a call is recorded: `isLive` is asked before each request.
public actor PersonaRunner {
    public struct Report: Sendable, Equatable {
        public var calls = 0
        public var requests = 0
        public var people = 0
        /// The archetypes this run wrote that passed the word check.
        public var archetypes = 0
        /// The calls this run took up: read, or left out for good. Not counted: a call that waits.
        public var handled = 0
        /// The calls that were due when the run started, before its limit.
        public var due = 0
        /// Why it stopped early, when it did.
        public var stopped: String?
    }

    /// The usual pace: sentences and archetypes for this many people in one run, and one person once in this many
    /// hours. Not held by it: the sentences that an older word check refused and a person's first archetype.
    public static let writesPerRun = 5
    static let writeGapHours = 20.0
    /// Tokens of one reply, for the estimate.
    static let extractOutputTokens = 450
    /// The most a reply can be, for the check before a request: a cap holds even for the longest reply.
    static let worstOutputTokens = 2_000
    static let writeInputTokens = 1_800
    static let writeOutputTokens = 500
    /// An archetype's request holds the shown traits only, no line of a call.
    static let archetypeInputTokens = 900
    static let archetypeOutputTokens = 250
    /// A person has enough shown traits for an archetype after about this many calls: for the estimate.
    static let archetypeCalls = 3

    private let paths: Paths
    private let llm: any LanguageModel
    private let extractor: PersonaExtractor
    private let writer: PersonaWriter
    private let namer: PersonaArchetypeWriter
    /// The dollars of an archetype's tokens, when the archetype has a model of its own.
    private let archetypePrice: (@Sendable (Int, Int) -> Double)?
    private let owner: String
    private let now: @Sendable () -> Date

    /// `llm` reads the calls and writes the sentences (a small step). `archetype`: the model of the archetype with
    /// its price, when it is another one (the People model); nil asks `llm` at the run's price.
    public init(paths: Paths, llm: any LanguageModel, owner: String,
                archetype: (llm: any LanguageModel, price: @Sendable (Int, Int) -> Double)? = nil, now: @escaping @Sendable () -> Date = Date.init) {
        self.paths = paths
        self.llm = llm
        extractor = PersonaExtractor(llm: llm)
        writer = PersonaWriter(llm: llm)
        namer = PersonaArchetypeWriter(llm: archetype?.llm ?? llm)
        archetypePrice = archetype?.price
        self.owner = owner
        self.now = now
    }

    /// The written calls whose stamp is not the one the step read, oldest first. A notes-only meeting never: Mossad
    /// did not hear its people. `since`: only calls from then on,
    /// and each call that was read before and changed since (a name, a correction, "Transcribe again"), however old.
    public static func due(_ records: [CallRecord], ledger: PersonaLedger, since: Date?, saved: CoachPeople, owner: String, newestFirst: Bool = false) -> [CallRecord] {
        records.filter { r in
            r.status == .written && r.moveTo == nil && !r.isNotesOnly && !r.utterances.isEmpty && !ledger.isRead(r, saved: saved, owner: owner) && (since.map { r.start >= $0 } ?? true || ledger.wasRead(r.id))
        }
        .sorted { newestFirst ? $0.start > $1.start : $0.start < $1.start }
    }

    /// The records as the coach reads them: the owner's lines under the owner's name of now.
    static func records(paths: Paths, owner: String) -> [CallRecord] {
        let identity = OwnerIdentity.read(name: owner, paths: paths)
        return ProcessingQueue(paths: paths).allRecords().map(identity.withCurrentName)
    }

    /// What a run would send, with no request: the calls, the requests, and the tokens. `price` gives the dollars
    /// of a request's tokens; `archetypePrice` those of the archetypes when their model is another one.
    public static func estimate(paths: Paths, owner: String, since: Date?, only: Set<String>? = nil, price: (Int, Int) -> Double,
                                archetypePrice: ((Int, Int) -> Double)? = nil)
        -> (calls: Int, requests: Int, input: Int, output: Int, dollars: Double) {
        let records = records(paths: paths, owner: owner)
        let saved = CoachPeople.read(paths: paths)
        let ledger = PersonaLedger.load(from: PersonaStore(paths: paths).directory)
        let due = due(records, ledger: ledger, since: since, saved: saved, owner: owner).filter { only?.contains($0.id) ?? true }
        // Each request is priced by itself: a model can price a request by the length of its own prompt.
        var requests = 0, input = 0, output = 0, dollars = 0.0
        var people: [String: Int] = [:]
        for r in due {
            let speakers = PersonaExtractor.speakers(in: r, saved: saved, owner: owner, excluded: saved.notProfiled, withOwner: true)
            for s in speakers where s.handle != PersonaExtractor.ownerHandle { people[s.person, default: 0] += 1 }
            guard let req = PersonaExtractor.request(for: r, speakers: speakers, owner: owner) else { continue }
            requests += 1
            let tokens = (req.system.count + req.user.count) / 4
            input += tokens
            output += extractOutputTokens
            dollars += price(tokens, extractOutputTokens)
        }
        // One request of sentences for each person who reaches 2 calls, and for each person with a sentence that an
        // older word check refused: those are asked for again with no new call. One person is one request.
        var writers = Set(people.filter { $0.value >= 2 }.keys)
        let store = PersonaStore(paths: paths)
        let answers = ((try? CoachProfile.load(from: paths.coach)) ?? CoachProfile()).answers
        for id in PersonaReads.readable(store, saved: saved) where !writers.contains(id) {
            guard saved.name(of: id) != nil, let persona = store.persona(of: id, saved: saved) else { continue }
            if PersonaTraits.build(persona, answers: answers).contains(where: PersonaWriter.dueAgain) { writers.insert(id) }
        }
        let writes = writers.count
        requests += writes
        input += writes * writeInputTokens
        output += writes * writeOutputTokens
        dollars += Double(writes) * price(writeInputTokens, writeOutputTokens)
        // One small request for the archetype of each person who gets enough calls for two shown traits.
        let named = people.values.filter { $0 >= archetypeCalls }.count
        requests += named
        dollars += Double(named) * (archetypePrice.map { $0(archetypeInputTokens, archetypeOutputTokens) } ?? price(archetypeInputTokens, archetypeOutputTokens))
        input += named * archetypeInputTokens
        output += named * archetypeOutputTokens
        return (due.count, requests, input, output, dollars)
    }

    /// `since`: the in-app step reads only calls from then on; the first fill passes nil. `callLimit` bounds one
    /// run. `canSpend` is asked before each request with that request's estimated dollars, for a hard cap.
    /// `only`: read these calls and no other (a phase of the budget). `writeGap`: one person's sentences once in 20 hours.
    /// `writeLimit`: the people of one run at the usual pace, for the sentences and the archetypes together; 0 writes
    /// nothing. The catch-up (`sentences`, `archetype`) goes over every person and stops as each request does: a
    /// call that records (`isLive`), or `canSpend`.
    /// `archetypeRead`: for a person id, the headline and the points of "How <first name> thinks" of the person's
    /// read, when the caller has them: the archetype's request gets them.
    public func run(since: Date?, only: Set<String>? = nil, callLimit: Int? = nil, newestFirst: Bool = false, writeLimit: Int = PersonaRunner.writesPerRun,
                    writeGap: Bool = true, isLive: @Sendable () async -> Bool,
                    canSpend: @Sendable (Double) -> Bool = { _ in true }, price: @Sendable (Int, Int) -> Double = { _, _ in 0 },
                    archetypeRead: @Sendable (String) -> [String] = { _ in [] }) async -> Report {
        var report = Report()
        let store = PersonaStore(paths: paths)
        let records = Self.records(paths: paths, owner: owner)
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var ledger = PersonaLedger.load(from: store.directory)
        let profile = (try? CoachProfile.load(from: paths.coach)) ?? CoachProfile()
        var due = Self.due(records, ledger: ledger, since: only == nil ? since : nil, saved: CoachPeople.read(paths: paths), owner: owner, newestFirst: newestFirst)
            .filter { only?.contains($0.id) ?? true }
        report.due = due.count
        if let callLimit { due = Array(due.prefix(callLimit)) }
        for r in due {
            if await isLive() { report.stopped = "a call is being recorded"; break }
            // The people may change during a long run: read them for each call.
            let saved = CoachPeople.read(paths: paths)
            let speakers = PersonaExtractor.speakers(in: r, saved: saved, owner: owner, excluded: saved.notProfiled, withOwner: true)
            let notTrue = Self.notTrue(speakers, profile: profile)
            let known = Self.knownLabels(speakers, store: store, saved: saved)
            if let req = PersonaExtractor.request(for: r, speakers: speakers, owner: owner, notTrue: notTrue, known: known) {
                guard canSpend(price((req.system.count + req.user.count) / 4, Self.worstOutputTokens)) else {
                    report.stopped = "the cap"
                    break
                }
                // A small on-device model cannot hold the moments: the step waits for a provider that can.
                if let small = llm as? any ContextLimitedModel,
                   await small.tokenCount(req.system + req.user) + Self.extractOutputTokens * 2 > small.contextTokens() {
                    report.stopped = "the model's context is too small"
                    Log.info("The persona step skips: the on-device model's context is too small for the moments of a call")
                    break
                }
            }
            do {
                let result = try await extractor.extract(r, speakers: speakers, owner: owner, notTrue: notTrue, known: known)
                if result.sent { report.requests += 1 }
                // The call's evidence, read again, replaces its old evidence for every person: a voice named as
                // someone else takes its moments from the first person.
                try PersonaStore.changing {
                    for id in Set(result.evidence.keys).union(store.people().filter { (try? store.load($0))?.calls.contains(r.id) == true }) {
                        var p = (try store.load(id)) ?? Persona(person: id, updated: now())
                        p.replace(callID: r.id, with: result.evidence[id] ?? [], at: now())
                        if p.isBare { store.delete(id) } else { try store.save(p) }
                    }
                }
                ledger.markRead(r, saved: saved, owner: owner)
                ledger.save(to: store.directory)
                report.calls += 1
                report.handled += 1
                // Counts and keys only, never words.
                Log.info("Persona step for \(r.id): \(result.kept) of \(result.proposed) pieces kept, \(result.ownerKept) of the owner's, \(speakers.count) speakers")
            } catch let e as SummaryError where e.isReply {
                // The model answered, but not in the shape asked: this call is left out, so it cannot block the others.
                // Its older evidence goes: a call read again after a change must not keep the moments of before.
                leaveOut(r, store: store, ledger: &ledger, saved: saved)
                report.handled += 1
                Log.error("The persona step left out \(r.id): \(e)")
            } catch {
                // A failure that repeats on one call: after a few, the call is left out and the later calls go on.
                ledger.failures[r.id, default: 0] += 1
                if ledger.failures[r.id, default: 0] >= PersonaLedger.maxFailures {
                    leaveOut(r, store: store, ledger: &ledger, saved: saved)
                    report.handled += 1
                    Log.error("The persona step left out \(r.id) after \(PersonaLedger.maxFailures) failures: \(error)")
                    continue
                }
                ledger.save(to: store.directory)
                Log.error("The persona step for \(r.id) waits: \(error)")
                report.stopped = "an error"
                break
            }
        }

        // A phase that only reads calls writes nothing.
        guard writeLimit > 0 else { return report }
        let saved = CoachPeople.read(paths: paths)
        var pass = WritePass(store: store, saved: saved, profile: profile, records: byID, ledger: ledger, report: report)
        // Each person with a file, so a run that stopped early loses none. The owner's traits need no sentence and
        // no archetype: they only sit beside a person's.
        let ids = Set(store.people().map { saved.isEmpty ? $0 : saved.canonical($0) }).subtracting([saved.owner].compactMap { $0 })
        // The people with the most calls first: theirs are the cards the owner opens.
        let people = ids.map { ($0, store.persona(of: $0, saved: saved)?.calls.count ?? 0) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.map(\.0)
        for person in people {
            guard let name = saved.name(of: person), !saved.notProfiled.contains(person) else { continue }
            // A person's sentences, then that person's archetype: a new sentence can change what an archetype stands
            // on, and the card is whole before the next person starts.
            guard await sentences(of: person, name: name, pass: &pass, writeLimit: writeLimit, writeGap: writeGap, isLive: isLive, canSpend: canSpend, price: price),
                  await archetype(of: person, name: name, pass: &pass, writeLimit: writeLimit, writeGap: writeGap, isLive: isLive, canSpend: canSpend, price: price,
                                  read: archetypeRead) else { break }
        }
        return pass.report
    }

    /// What the writes of one run keep.
    private struct WritePass {
        let store: PersonaStore
        let saved: CoachPeople
        let profile: CoachProfile
        let records: [String: CallRecord]
        var ledger: PersonaLedger
        var report: Report
        /// The people this run wrote for at the usual pace: the sentences and the archetype of one person count once.
        var usual: Set<String> = []
    }

    /// The sentences of one person. The catch-up, with no limit of people and no gap: the sentences that an older
    /// word check refused, one request after the other until none is left. Every other sentence at the usual pace.
    /// False when the run must stop.
    private func sentences(of person: String, name: String, pass: inout WritePass, writeLimit: Int, writeGap: Bool, isLive: @Sendable () async -> Bool,
                           canSpend: @Sendable (Double) -> Bool, price: @Sendable (Int, Int) -> Double) async -> Bool {
        let store = pass.store, saved = pass.saved, records = pass.records
        var left = Int.max, counted = false
        while let persona = store.persona(of: person, saved: saved) {
            let traits = PersonaTraits.build(persona, answers: pass.profile.answers)
            // Each request of the catch-up leaves fewer: an answer has the check of now, and so has what got none.
            let again = traits.filter(PersonaWriter.dueAgain).count
            if again == 0 || again >= left {
                guard left == Int.max, traits.contains(where: PersonaWriter.needsText), pass.usual.count < writeLimit else { return true }
                if writeGap, let last = pass.ledger.written[person], now().timeIntervalSince(last) < Self.writeGapHours * 3600 { return true }
            }
            left = again
            if await isLive() { pass.report.stopped = "a call is being recorded"; return false }
            guard canSpend(price(Self.writeInputTokens, Self.worstOutputTokens)) else { pass.report.stopped = "the cap"; return false }
            let first = PersonNames.first(name)
            let calls = persona.calls.compactMap { records[$0] }
            let names = Set(saved.others.map(\.name)).union(calls.flatMap { $0.speakerNames.values }).union([owner]).subtracting([name])
            let tried = PersonaWriter.tried(traits)
            do {
                let owner = owner
                let texts = try await writer.write(traits, first: first, line: { Self.line($0, records: records, person: person, name: name, owner: owner, saved: saved) },
                                                   notTrue: Self.rejected(person, profile: pass.profile, first: first), topicTerms: PersonaWords.topicTerms(calls),
                                                   names: names, now: now(), retry: canSpend(price(Self.writeInputTokens * 2, Self.worstOutputTokens * 2)))
                pass.report.requests += 1
                if again == 0 { pass.usual.insert(person) }
                // The wait starts with the request, not with a good reply: a reply with nothing usable would be asked
                // again at each run, each hour and after each call.
                pass.ledger.written[person] = now()
                pass.ledger.save(to: store.directory)
                try keep(texts.merging(tried) { answer, _ in answer }, of: person, in: store)
                guard !texts.isEmpty else { continue }
                pass.ledger.written[person] = now()
                pass.ledger.save(to: store.directory)
                if !counted { pass.report.people += 1 }
                counted = true
                Log.info("Persona sentences for one person: \(texts.count) traits, \(texts.values.filter { $0.statement.isEmpty }.count) failed the word check")
            } catch let e as SummaryError where e.isReply {
                // A refusal or a reply in another shape: asking again gives the same, so this person waits as after
                // sentences, and the others still get theirs.
                pass.report.requests += 1
                if again == 0 { pass.usual.insert(person) }
                pass.ledger.written[person] = now()
                pass.ledger.save(to: store.directory)
                try? keep(tried, of: person, in: store)
                Log.error("The persona sentences for one person wait: \(e)")
                return true
            } catch {
                Log.error("The persona sentences wait: \(error)")
                pass.report.stopped = "an error"
                return false
            }
        }
        return true
    }

    private func keep(_ texts: [String: PersonaText], of person: String, in store: PersonaStore) throws {
        guard !texts.isEmpty else { return }
        try PersonaStore.changing {
            var own = (try store.load(person)) ?? Persona(person: person, updated: now())
            for (id, text) in texts { own.texts[id] = text }
            own.updated = now()
            try store.save(own)
        }
    }

    /// The archetype of one person, when one is due. A person's first one is part of the catch-up, with no limit of
    /// people and no gap; a rewrite has the usual pace. False when the run must stop.
    private func archetype(of person: String, name: String, pass: inout WritePass, writeLimit: Int, writeGap: Bool, isLive: @Sendable () async -> Bool,
                           canSpend: @Sendable (Double) -> Bool, price runPrice: @Sendable (Int, Int) -> Double, read: @Sendable (String) -> [String]) async -> Bool {
        func price(_ input: Int, _ output: Int) -> Double { archetypePrice?(input, output) ?? runPrice(input, output) }
        let store = pass.store, saved = pass.saved
        guard let persona = store.persona(of: person, saved: saved) else { return true }
        let traits = PersonaTraits.build(persona, answers: pass.profile.answers)
        // A person with a read that shows gets the archetype from it (`PersonPortraitRun`), never from the habits.
        let hasRead = pass.profile.note(on: name, people: saved)?.value.brief?.shows(ofOwner: false) == true
        guard PersonaArchetype.needsWrite(current: persona.archetype, traits: traits, hasRead: hasRead) else { return true }
        // First means never asked for: a first request with no usable reply has the usual pace from then on, so
        // it is not sent again at each run.
        let first = persona.archetype == nil && pass.ledger.archetypes[person] == nil
        if !first {
            guard pass.usual.contains(person) || pass.usual.count < writeLimit else { return true }
            // The same gap as the sentences, from the last request. The owner's "Not right" since then does not wait.
            if writeGap, let last = pass.ledger.archetypes[person], now().timeIntervalSince(last) < Self.writeGapHours * 3600,
               (persona.archetype?.written ?? .distantPast) <= last { return true }
        }
        if await isLive() { pass.report.stopped = "a call is being recorded"; return false }
        guard canSpend(price(Self.archetypeInputTokens, Self.worstOutputTokens)) else { pass.report.stopped = "the cap"; return false }
        let calls = persona.calls.compactMap { pass.records[$0] }
        let names = Set(saved.others.map(\.name)).union(calls.flatMap { $0.speakerNames.values }).union([owner]).subtracting([name])
            .filter { !$0.hasPrefix("Speaker ") }
        let at = now()
        do {
            let made = try await namer.write(traits, current: persona.archetype, name: name, read: read(person), topicTerms: PersonaWords.topicTerms(calls),
                                             names: names, now: at, retry: canSpend(price(Self.archetypeInputTokens * 2, Self.worstOutputTokens * 2)))
            pass.report.requests += 1
            if !first { pass.usual.insert(person) }
            pass.ledger.archetypes[person] = at
            pass.ledger.save(to: store.directory)
            guard let made else { return true }
            let kept = try PersonaStore.changing {
                // The owner's "Not right" or "Rename…" during the request wins: the next run decides again.
                guard store.persona(of: person, saved: saved)?.archetype == persona.archetype else { return false }
                // `updated` stays: it dates what the copy for the phone carries, and an archetype is not in it.
                var own = (try store.load(person)) ?? Persona(person: person, updated: at)
                own.archetype = made
                try store.save(own)
                return true
            }
            guard kept else { return true }
            if made.refused == nil { pass.report.archetypes += 1 }
            Log.info("Persona archetype for one person: \(made.refused == nil ? "written" : "refused by the word check"), \(made.traits.count) traits")
        } catch let e as SummaryError where e.isReply {
            pass.report.requests += 1
            if !first { pass.usual.insert(person) }
            pass.ledger.archetypes[person] = at
            pass.ledger.save(to: store.directory)
            Log.error("The persona archetype for one person waits a day: \(e)")
        } catch {
            Log.error("The persona archetypes wait: \(error)")
            pass.report.stopped = "an error"
            return false
        }
        return true
    }

    /// A call that is left out for good: read as it is now, with none of its evidence of before.
    private func leaveOut(_ r: CallRecord, store: PersonaStore, ledger: inout PersonaLedger, saved: CoachPeople) {
        PersonaStore.changing {
            for id in store.people() {
                guard var p = (try? store.load(id)) ?? nil, p.calls.contains(r.id) else { continue }
                p.replace(callID: r.id, with: [], at: now())
                if p.isBare { store.delete(id) } else { try? store.save(p) }
            }
        }
        ledger.markRead(r, saved: saved, owner: owner)
        ledger.save(to: store.directory)
    }

    /// The words of a moment and the line before it, with the person as P1, the owner as Owner, and others' names
    /// as "another person".
    static func line(_ p: PersonaPointer, records: [String: CallRecord], person: String, name: String, owner: String, saved: CoachPeople) -> (text: String, before: String?)? {
        guard let r = records[p.callID], let u = p.utterance(in: r, person: person, saved: saved), let i = r.utterances.firstIndex(of: u) else { return nil }
        var names: [(String, String)] = [(name, "P1"), (owner, "Owner")]
        for other in Set(r.speakerNames.values).subtracting([name, owner]) where !other.hasPrefix("Speaker ") { names.append((other, "another person")) }
        names.append((PersonNames.first(name), "P1"))
        names.sort { $0.0.count > $1.0.count }
        let before = i > 0 ? PersonaExtractor.replaceNames(String(r.utterances[i - 1].text.prefix(PersonaExtractor.lineCharacters)), names) : nil
        return (PersonaExtractor.replaceNames(String(u.text.prefix(PersonaExtractor.lineCharacters)), names), before)
    }

    /// The free labels each person has already, so the model uses the same label for the same habit.
    static func knownLabels(_ speakers: [PersonaExtractor.Speaker], store: PersonaStore, saved: CoachPeople) -> [String] {
        speakers.compactMap { s in
            let labels = Set((store.persona(of: s.person, saved: saved)?.evidence ?? []).filter { $0.dimension.hasPrefix(PersonaDimension.freePrefix) }
                .map { "\($0.dimension) \($0.value)" }).sorted()
            return labels.isEmpty ? nil : "Labels already used for \(s.handle), use them again when they fit: " + labels.joined(separator: ", ")
        }
    }

    /// What the owner said is not true of these people, with their handles: the statements of blocked traits.
    static func notTrue(_ speakers: [PersonaExtractor.Speaker], profile: CoachProfile) -> [String] {
        speakers.flatMap { s -> [String] in
            let first = PersonNames.first(s.name)
            return rejected(s.person, profile: profile, first: first).map { $0.replacingOccurrences(of: "P1", with: s.handle) }
        }
    }

    /// The statements the owner answered "No, never again" for a person, with the person as P1, and the reasons the
    /// owner gave for a no about them.
    static func rejected(_ person: String, profile: CoachProfile, first: String) -> [String] {
        let blocked = profile.answers.filter { $0.traitID != nil && $0.person == person && $0.verdict == .never }.map(\.text)
        let reasons = profile.guidance(about: person).map(\.text)
        return (blocked + reasons).map { $0.replacingOccurrences(of: "\\b\(NSRegularExpression.escapedPattern(for: first))\\b", with: "P1", options: .regularExpression) }
    }
}

extension SummaryError {
    /// A reply that came back in another shape: asking again gives the same.
    var isReply: Bool {
        switch self {
        case .malformed, .refused, .cutOff: true
        default: false
        }
    }
}
