import Foundation

/// The portrait step's own lines in `person-reads.json`: the requests that failed, and what the requests of the
/// last 30 days cost. Additive: a build from before it reads the file without them.
public struct PersonPortraitLedger: Codable, Equatable, Sendable {
    /// The last request of a person, or of the owner, while it has not succeeded.
    public struct Try: Codable, Equatable, Sendable {
        public var date: Date
        /// The requests that failed one after the other.
        public var failures: Int
        /// The read that the request was for (`PersonBrief.updated`). Nil for the owner.
        public var readUpdated: Date?

        public init(date: Date, failures: Int, readUpdated: Date? = nil) {
            self.date = date
            self.failures = failures
            self.readUpdated = readUpdated
        }
    }

    public struct Spend: Codable, Equatable, Sendable {
        public var date: Date
        public var dollars: Double
    }

    public var people: [String: Try] = [:]
    public var owner: Try?
    public var spends: [Spend] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case people, owner, spends }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = (try? c.decodeIfPresent([String: Try].self, forKey: .people)) ?? [:]
        owner = try? c.decodeIfPresent(Try.self, forKey: .owner)
        spends = (try? c.decodeIfPresent([Spend].self, forKey: .spends)) ?? []
    }

    /// The dollars of the portrait requests in the cap's days.
    public func spent(now: Date) -> Double {
        spends.filter { now.timeIntervalSince($0.date) < PersonPortraitRun.capDays * 86_400 }.reduce(0) { $0 + $1.dollars }
    }

    public mutating func note(dollars: Double, at now: Date) {
        spends.removeAll { now.timeIntervalSince($0.date) >= PersonPortraitRun.capDays * 86_400 }
        if dollars > 0 { spends.append(Spend(date: now, dollars: dollars)) }
    }

    var isEmpty: Bool { people.isEmpty && owner == nil && spends.isEmpty }
}

/// When a portrait is due. Pure.
public enum PersonPortraitDue {
    /// Two dates of one read: a date that went through a file may have lost its part of a second.
    static func sameRead(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 1 }

    /// A person with a read that shows: no portrait yet, a read that was written again since the portrait, a dial,
    /// a chip, or a tile whose points all left the read (the owner's "Not right" on a point does not change the
    /// read's date), or an archetype that the owner's "Not right" emptied. `points`: the ids of the read's points
    /// now (`PersonBrief.pointIDs`); nil does not compare. A request that failed waits `retryHours`; after
    /// `maxFailures` in a row the person waits for the next read.
    public static func person(portrait: PersonaPortrait?, archetype: PersonaArchetype?, readUpdated: Date, points: Set<String>? = nil,
                              last: PersonPortraitLedger.Try?, now: Date) -> Bool {
        let wants = portrait.map { p in !sameRead(p.readUpdated, readUpdated) || (points.map(p.isStale) ?? false) } ?? true
        guard wants || archetype?.waitsForName == true else { return false }
        guard let last, last.failures > 0, last.readUpdated.map({ sameRead($0, readUpdated) }) ?? false else { return true }
        if last.failures >= PersonReadBacklog.maxFailures { return false }
        return now.timeIntervalSince(last.date) >= PersonReadBacklog.retryHours * 3600
    }

    /// The owner: no dials yet, or dials of `ownerDays` ago with `ownerCalls` calls written since. A request that
    /// failed waits `retryHours`; after `maxFailures` in a row, `ownerDays`. The run asks two times: first with the
    /// calls that the coach reviewed since, which needs no meeting, then with the written calls themselves. It
    /// asks only when a person has a read that shows (`PersonPortraitRun.shown`).
    public static func owner(portrait: PersonaPortrait?, callsSince: Int, last: PersonPortraitLedger.Try?, now: Date) -> Bool {
        let wants = portrait.map { now.timeIntervalSince($0.written) >= PersonPortraitRun.ownerDays * 86_400 && callsSince >= PersonPortraitRun.ownerCalls } ?? true
        guard wants else { return false }
        guard let last, last.failures > 0 else { return true }
        let wait = last.failures >= PersonReadBacklog.maxFailures ? PersonPortraitRun.ownerDays * 86_400 : PersonReadBacklog.retryHours * 3600
        return now.timeIntervalSince(last.date) >= wait
    }
}

/// One run of the portraits, right after the reads and by their gates: the owner's dials first, then one request
/// for each person whose portrait is due, the person with the most calls first. Never while a call records. It
/// needs no yes from the owner: a request is small, the 30 days have a cap of their own, and nothing goes before
/// one person has a read that shows. The cost is the coach's, with no call, as the reads' is.
public enum PersonPortraitRun {
    public struct Outcome: Sendable, Equatable {
        /// The people whose portrait was due at the start.
        public var due = 0
        public var requests = 0
        /// The portraits of people that were saved, and the archetypes among them whose words passed.
        public var people = 0
        public var archetypes = 0
        /// The answers whose archetype was refused two times, or had no name or no line.
        public var refused = 0
        /// The owner's dials were saved.
        public var owner = false
        public var failed = 0
        /// The answers that came back and were not saved: the person went away or keeps no read since the request
        /// went, or the read was written again.
        public var notSaved = 0
        /// Why the run ended early: "a call", "the coach is off", "the cap", "an error", "the people could not be read".
        public var stopped: String?

        public var changed: Bool { people > 0 || owner }

        /// One line for the log: counts and a stop reason, never a name or a word of an answer. Nil for a run that
        /// had nothing to do.
        public var line: String? {
            guard due + requests + failed + notSaved > 0 else { return nil }
            return "Person portrait: \(due) due, \(requests) requests, \(people) portraits, \(archetypes) archetypes, \(refused) refused, "
                + "the owner's dials \(owner ? "written" : "not written"), \(failed) failed, \(notSaved) not saved" + (stopped.map { ", stopped: \($0)" } ?? "")
        }
    }

    /// The dollars that the portrait requests of a profile may cost in any `capDays`, with a known price.
    public static let capDollars = 5.0
    public static let capDays = 30.0
    public static let ownerDays = 14.0
    public static let ownerCalls = 5
    /// The reply of one request, for the test before it is sent: an answer is short.
    static let outputTokens = 1_500
    /// Two people in a row whose request fails end the run: the provider does not answer.
    static let failuresInARow = 2

    /// The dollars left in the cap. Nil is no limit of dollars: a price that is not known, or a model on this Mac.
    /// Then the counts are the limit: one request for a person in a run, and the waits after a failure.
    static func room(_ ledger: PersonPortraitLedger?, priceKnown: Bool, free: Bool, now: Date) -> Double? {
        guard priceKnown, !free else { return nil }
        return max(0, capDollars - (ledger?.spent(now: now) ?? 0))
    }

    static func cost(system: String, user: String, price: (Int, Int) -> Double) -> Double {
        price(Int((Double(system.count + user.count) / PersonReadBacklog.charactersPerToken).rounded(.up)), outputTokens)
    }

    /// The owner's request holds whole conversations: it is not for a model of small context or a model on this Mac.
    /// The reads' own test of such a model (the one that gives it one request at a time).
    static func ownerFits(llm: any LanguageModel, service: UsageEvent.Service) -> Bool {
        !(llm is any ContextLimitedModel || service == .local)
    }

    /// The log's line for a request that failed: the kind of the error, never its text, which can hold the words
    /// of a reply or a path.
    static func failureLine(_ error: any Error, owner: Bool) -> String {
        (owner ? "The owner's dials wait: " : "A person's portrait waits: ") + SmallTalkRunner.kind(error)
    }

    /// A person whose read shows on the person's page.
    public struct Shown: Sendable, Equatable {
        public var person: String
        public var name: String
        public var brief: PersonBrief
    }

    /// The people whose read shows, by the page's own rules: a live person who is not the owner and keeps a read,
    /// the one live person of that name (`CoachPeople.sharedName`, the owner too), with a read in the style of now.
    public static func shown(saved: CoachPeople, profile: CoachProfile) -> [Shown] {
        saved.others.compactMap { other in
            guard !saved.notProfiled.contains(other.id), !saved.sharedName(other.name),
                  let brief = profile.note(on: other.name, people: saved)?.value.brief, brief.shows(ofOwner: false) else { return nil }
            return Shown(person: other.id, name: other.name, brief: brief)
        }
    }

    /// `spent(since)`: the coach's dollars with no call in the usage log from a time on. `isLive` and `isOn` are
    /// asked before each request, `isLive` also before the second request of a refused answer.
    ///
    /// What is due is decided first, from the people, the coach's memory, the persona files, and the ledger: a run
    /// with nothing due reads no meeting (`meetings`, the one read of every `call.json`). A run can take minutes, so
    /// before each person it reads again the people, the read, and whether each call of the read's proofs is still
    /// here, and it reads the people and the read once more before it saves.
    public static func run(llm: any LanguageModel, paths: Paths, owner: String, model: String, service: UsageEvent.Service,
                           now: @escaping @Sendable () -> Date = Date.init, calendar: Calendar = .current, spent: @escaping @Sendable (Date) -> Double,
                           isLive: @escaping @Sendable () async -> Bool, isOn: @escaping @Sendable () async -> Bool = { true },
                           meetings: @Sendable (Paths, String) -> PersonReadEvidence.Context = { PersonReadEvidence.Context.load(paths: $0, owner: $1, facts: []) }) async -> Outcome {
        var out = Outcome()
        if await isLive() { out.stopped = "a call"; return out }
        let saved = CoachPeople.read(paths: paths)
        let profile = CoachProfile.peek(in: paths.coach)
        let store = PersonaStore(paths: paths)
        let price = PersonReadBacklog.price(service: service, model: model)
        let free = service == .local
        let start = PersonaBudget.second(now())
        var ledger = PersonReadLedger.load(from: paths.coach)
        func roomNow() -> Double? { room(ledger.portraits, priceKnown: price.known, free: free, now: now()) }
        /// The ledger as the disk has it now, with one change of the portrait's own lines: a yes in Settings during
        /// a request must not be lost.
        func note(_ change: (inout PersonPortraitLedger) -> Void) {
            ledger = PersonReadLedger.load(from: paths.coach)
            var own = ledger.portraits ?? PersonPortraitLedger()
            change(&own)
            ledger.portraits = own.isEmpty ? nil : own
            ledger.save(to: paths.coach)
        }
        func gate() async -> String? {
            if await isLive() { return "a call" }
            return await isOn() ? nil : "the coach is off"
        }

        // The people whose portrait is due, the one with the most calls first. A file of a later build cannot be
        // saved here, and a read with no words has nothing to make a card from: neither is asked for.
        struct Candidate {
            var person: String
            var name: String
            var calls: Int
        }
        let shows = shown(saved: saved, profile: profile)
        var candidates: [Candidate] = []
        for one in shows where PersonPortraitWriter.hasPoints(one.brief) && store.canSave(one.person) {
            let persona = store.persona(of: one.person, saved: saved)
            guard PersonPortraitDue.person(portrait: persona?.portrait, archetype: persona?.archetype, readUpdated: one.brief.updated, points: one.brief.pointIDs,
                                           last: ledger.portraits?.people[one.person], now: now()) else { continue }
            candidates.append(Candidate(person: one.person, name: one.name, calls: one.brief.calls))
        }
        candidates.sort { ($0.calls, $1.person) > ($1.calls, $0.person) }
        out.due = candidates.count

        // The owner's dials show only as the ring beside a person's dot: with no read that shows, they are not due.
        // The calls that the coach reviewed since the dials say, with no meeting read, whether there can be new ones.
        var me: String?
        if !shows.isEmpty, ownerFits(llm: llm, service: service), let id = saved.owner.map(saved.canonical), !saved.notProfiled.contains(id), store.canSave(id) {
            let current = store.persona(of: id, saved: saved)?.portrait
            let reviewed = current.map { p in profile.history.filter { $0.date > p.written }.count } ?? 0
            if PersonPortraitDue.owner(portrait: current, callsSince: reviewed, last: ledger.portraits?.owner, now: now()) { me = id }
        }
        guard me != nil || !candidates.isEmpty else { return out }

        let context = meetings(paths, owner)

        // The owner's own dials first. A failure here does not stop the people.
        if let me {
            let own = context.records.values.filter { !$0.isNotesOnly && !PersonaExtractor.ownerKeys($0, owner: owner).isEmpty }
            let current = store.persona(of: me, saved: saved)?.portrait
            let since = current.map { p in own.filter { $0.start > p.written }.count } ?? own.count
            if PersonPortraitDue.owner(portrait: current, callsSince: since, last: ledger.portraits?.owner, now: now()), let pack = OwnerPortraitWriter.pack(context: context) {
                if let reason = await gate() { out.stopped = reason; return out }
                let cost = cost(system: OwnerPortraitWriter.system, user: OwnerPortraitWriter.user(pack), price: price.cost)
                if roomNow().map({ cost <= $0 + PersonReadRun.roomSlack }) ?? true {
                    let before = spent(start)
                    do {
                        let reply = try await OwnerPortraitWriter(llm: llm).ask(pack)
                        out.requests += 1
                        let after = CoachPeople.read(paths: paths)
                        if after.owner.map(after.canonical) == me, !after.notProfiled.contains(me) {
                            let made = OwnerPortraitWriter.checked(reply, pack: pack, calls: own.count, now: now(), isHere: { PersonReadRun.isHere($0, paths: paths) })
                            try PersonaStore.changing {
                                var file = (try store.load(me)) ?? Persona(person: me, updated: .distantPast)
                                file.portrait = made.portrait
                                try store.save(file)
                            }
                            out.owner = true
                        } else {
                            out.notSaved += 1
                        }
                        note { $0.owner = nil; $0.note(dollars: max(0, spent(start) - before), at: now()) }
                    } catch {
                        Log.error(failureLine(error, owner: true))
                        out.failed += 1
                        note { $0.owner = PersonPortraitLedger.Try(date: now(), failures: ($0.owner?.failures ?? 0) + 1); $0.note(dollars: max(0, spent(start) - before), at: now()) }
                    }
                }
            }
        }

        let records = context.records.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let writer = PersonPortraitWriter(llm: llm)
        var failures = 0

        for candidate in candidates {
            if let reason = await gate() { out.stopped = reason; break }
            // The people as they are now, and the read as it is now.
            let people = CoachPeople.read(paths: paths)
            switch PersonReadRun.subject(candidate.person, start: saved, now: people) {
            case .reads: break
            case .noRead, .gone: continue
            case .unknown: out.stopped = "the people could not be read"
            }
            if out.stopped != nil { break }
            let name = people.name(of: candidate.person) ?? candidate.name
            guard !people.sharedName(name), let brief = CoachProfile.peek(in: paths.coach).note(on: name, people: people)?.value.brief, brief.shows(ofOwner: false),
                  PersonPortraitWriter.hasPoints(brief) else { continue }
            let persona = store.persona(of: candidate.person, saved: people)
            // The meetings as they are now: a call that left since the meetings were read gives no line and no number.
            let gone = PersonPortraitWriter.momentCalls(brief).union(context.readCalls(of: candidate.person)).filter { !PersonReadRun.isHere($0, paths: paths) }
            let talk = ChatTools.talk(PersonRelation(name: name, personID: candidate.person, owner: owner, records: records.filter { !gone.contains($0.id) },
                                                     nameIsUnique: true, now: now(), calendar: calendar))
            let input = PersonPortraitWriter.input(person: candidate.person, name: name, brief: brief, context: context, talk: talk, gone: gone)
            guard !input.points.isEmpty else { continue }
            let cost = cost(system: PersonPortraitWriter.system, user: PersonPortraitWriter.user(input, current: persona?.archetype), price: price.cost)
            let room = roomNow()
            guard room.map({ cost <= $0 + PersonReadRun.roomSlack }) ?? true else { out.stopped = "the cap"; break }
            let before = spent(start)
            let sameRead = persona?.portrait.map { PersonPortraitDue.sameRead($0.readUpdated, brief.updated) } ?? false
            do {
                // A second request, for an answer that was refused, never goes during a call, and only when it fits
                // in the cap too.
                let result = try await writer.write(input, current: persona?.archetype, sameRead: sameRead, now: now(), retry: {
                    if await isLive() { return .stop }
                    return room.map { max(0, spent(start) - before) + cost <= $0 + PersonReadRun.roomSlack } ?? true ? .ask : .settle
                })
                out.requests += result.made.requests
                failures = 0
                var made = result.made
                // The request took a while: nothing is saved for a person who went away or keeps no read now, whose
                // read was written again meanwhile, or who lost a point that the answer stands on ("Not right").
                // Nothing is noted, so the next run decides again.
                let after = CoachPeople.read(paths: paths)
                let still = PersonReadRun.subject(candidate.person, start: saved, now: after)
                let read = after.name(of: candidate.person).flatMap { CoachProfile.peek(in: paths.coach).note(on: $0, people: after)?.value.brief }
                let sameNow = read.map { $0.shows(ofOwner: false) && PersonPortraitDue.sameRead($0.updated, brief.updated) && !made.portrait.isStale(read: $0.pointIDs) } ?? false
                if still != .reads || !sameNow {
                    out.notSaved += 1
                    note { $0.note(dollars: max(0, spent(start) - before), at: now()) }
                    if still == .unknown { out.stopped = "the people could not be read"; break }
                    continue
                }
                // A meeting that left during the request is no proof.
                let calls = Set((made.portrait.dials.flatMap(\.moments) + made.portrait.chips.flatMap(\.moments) + made.portrait.superpowerMoments
                                 + made.portrait.kryptoniteMoments).map(\.callID))
                for id in calls where !PersonReadRun.isHere(id, paths: paths) { made.portrait.forget(callID: id) }
                let archetype = made.archetype
                let savedArchetype = try PersonaStore.changing { () -> Bool in
                    var file = (try store.load(candidate.person)) ?? Persona(person: candidate.person, updated: .distantPast)
                    file.portrait = made.portrait
                    // The owner's "Not right" or "Rename…" during the request wins: the next run decides again.
                    let untouched = store.persona(of: candidate.person, saved: after)?.archetype == persona?.archetype
                    if let archetype, untouched { file.archetype = archetype }
                    try store.save(file)
                    return archetype != nil && untouched
                }
                out.people += 1
                if made.refused.isEmpty, savedArchetype { out.archetypes += 1 }
                if !made.refused.isEmpty { out.refused += 1 }
                note { $0.people[candidate.person] = nil; $0.note(dollars: max(0, spent(start) - before), at: now()) }
            } catch let stopped as PersonPortraitWriter.Stopped {
                // A call started before the second request: half an answer settles nothing, and the next run asks again.
                out.requests += stopped.requests
                out.notSaved += 1
                note { $0.note(dollars: max(0, spent(start) - before), at: now()) }
                out.stopped = "a call"
                break
            } catch {
                Log.error(failureLine(error, owner: false))
                out.failed += 1
                failures += 1
                note {
                    let last = $0.people[candidate.person]
                    let same = last?.readUpdated.map { PersonPortraitDue.sameRead($0, brief.updated) } ?? false
                    $0.people[candidate.person] = PersonPortraitLedger.Try(date: now(), failures: (same ? last?.failures ?? 0 : 0) + 1, readUpdated: brief.updated)
                    $0.note(dollars: max(0, spent(start) - before), at: now())
                }
                if failures >= failuresInARow { out.stopped = "an error"; break }
            }
        }
        return out
    }
}
