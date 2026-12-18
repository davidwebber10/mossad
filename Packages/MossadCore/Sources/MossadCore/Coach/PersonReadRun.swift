import Foundation

/// What the person's page shows in place of the coach's read.
public enum PersonReadStatus: Equatable, Sendable {
    case read(PersonBrief)
    /// "Mossad needs more calls with Sam for a read: 3 of 5".
    case needsMore(String)
    /// Over the bar, and the read in the style of now is not written yet.
    case reading(String)
    /// Over the bar, and the first round of the reads waits for the owner's yes in Settings › Coach.
    case waitsForYes(String)
    /// Over the bar, and the person's last request failed: the coach tries again by itself.
    case triesAgain(String)

    public static let yesLine = "Mossad writes this read after your yes in Settings › Coach."

    /// `bar`: nil for a person with no read call. `brief`: the person's read as the memory has it, in any style.
    /// `round`: where the first round is, as the ledger says it (`PersonReadLedger.round`); nil when it is not known.
    /// `triesAgain`: the person's last request failed and its next try waits (`PersonReadLedger.triesAgain`).
    public static func of(first: String, bar: PersonReadBar?, brief: PersonBrief?, round: PersonReadRound? = nil, triesAgain: Bool = false) -> PersonReadStatus {
        if let brief, brief.shows(ofOwner: false) { return .read(brief) }
        let bar = bar ?? PersonReadBar(calls: 0, days: 0, talkSeconds: 0)
        if let line = bar.line(first: first) { return .needsMore(line) }
        if triesAgain { return .triesAgain("The coach could not write a read of \(first). It tries again within a day.") }
        if round == .needsYes { return .waitsForYes(yesLine) }
        return .reading("The coach is reading your calls with \(first).")
    }

    public var line: String? {
        switch self {
        case .read: nil
        case .needsMore(let line), .reading(let line), .waitsForYes(let line), .triesAgain(let line): line
        }
    }
}

/// A sentence of a person's read that the owner called not right. It is kept apart from the coach's questions,
/// so only the read's own writer and checks find it: a sentence about one person has no place in the review of a call.
public struct ReadRejection: Codable, Equatable, Sendable, Hashable {
    public var text: String
    /// The person's id in the people store, on a sure match only, and the name at that time.
    public var person: String?
    public var name: String
    public var date: Date

    public init(text: String, person: String?, name: String, date: Date) {
        self.text = text
        self.person = person
        self.name = name
        self.date = date
    }

    var key: String { "\(person ?? PersonNames.key(name))|\(PersonBrief.Point.id(of: text))" }
}

extension CoachProfile {
    /// The owner's "Not right" on a point of a person's read: the point goes, with each advice point that rests
    /// on it, and its words go to `readRejections`, so the next read is told never to write it again and code drops
    /// it if it comes back. False when the read has no such point.
    @discardableResult
    public mutating func notRight(point id: String, of name: String, people saved: CoachPeople = .none, now: Date = Date()) -> Bool {
        guard let note = note(on: name, people: saved), var brief = note.value.brief else { return false }
        func pointID(_ p: PersonBrief.Point) -> String { p.id ?? PersonBrief.Point.id(of: p.text) }
        var gone: [String] = []
        if PersonBrief.Point.id(of: brief.headline) == id, brief.headline.nonBlank != nil {
            gone.append(brief.headline)
            // The next insight takes the headline's place and leaves its section.
            var next: PersonBrief.Point?
            for s in brief.sections.indices where next == nil {
                if let i = brief.sections[s].points.firstIndex(where: { $0.restsOn == nil }) { next = brief.sections[s].points.remove(at: i) }
            }
            brief.headline = next?.text ?? ""
            brief.headlineMoments = next?.moments
        }
        for s in brief.sections.indices {
            let before = brief.sections[s].points
            brief.sections[s].points.removeAll { pointID($0) == id || $0.restsOn == id }
            gone += before.filter { pointID($0) == id }.map(\.text)
        }
        guard !gone.isEmpty else { return false }
        brief.sections.removeAll { $0.points.isEmpty }
        people[note.key]?.brief = brief
        let person = saved.id(of: name) ?? note.value.person
        let new = gone.map { ReadRejection(text: $0, person: person, name: name, date: now) }
        readRejections = Self.mergedRejections(readRejections, new)
        return true
    }

    /// What the owner called not right in the read of one person: by the id of now, or by the name where the
    /// rejection has no id.
    public func readRejections(of person: String, name: String, people saved: CoachPeople) -> [String] {
        (readRejections ?? []).filter { r in
            r.person.map { saved.canonical($0) == person } ?? (PersonNames.key(r.name) == PersonNames.key(name))
        }.map(\.text)
    }

    /// Both lists, each sentence of a person once, the oldest first.
    static func mergedRejections(_ a: [ReadRejection]?, _ b: [ReadRejection]?) -> [ReadRejection]? {
        var seen: Set<String> = []
        return ((a ?? []) + (b ?? [])).sorted { $0.date < $1.date }.filter { seen.insert($0.key).inserted }.nonEmpty
    }
}

/// One run of the reads in the app. After the owner's yes, the first round goes through every person over the bar
/// in this one run; the rewrites after it are 3 people for a run. The requests of up to `width` people are out at
/// the same time, since one takes minutes; everything else happens in one place, one answer after the other, in the
/// order the answers arrive. Never while a call records. The cost is the coach's, with no call.
public enum PersonReadRun {
    public struct Outcome: Sendable, Equatable {
        /// The people whose requests went, and the reads that were saved.
        public var tried = 0
        public var written = 0
        public var requests = 0
        /// The people whose request failed: tried again after `PersonReadBacklog.retryHours`.
        public var failed = 0
        public var decision: PersonReadBacklog.Decision = .done
        public var estimate: PersonReadBacklog.Estimate?
        /// The line for Settings > Coach while the first round waits, and what a yes would give.
        public var note: String?
        public var yesGives: Double?
        /// What the row offers, for the check of the yes (`YesOffer.approves`).
        public var offer: YesOffer?
        /// Why the run ended early: "a call", "the coach is off", "the cap", "the cap of the rewrites", "an error",
        /// "the provider is busy", "the people could not be read", "the run was cancelled".
        public var stopped: String?
        /// How far the first round is. Nil when no round runs: before the yes, and after the round.
        public var progress: PersonReadBacklog.Progress?
        /// The reads that came back and were not saved: the person went away or keeps no read since the request
        /// went, or a meeting of the pack left.
        public var notSaved = 0
        /// The requests that were out when the run's own task was cancelled: ended, with nothing saved and no
        /// failure of the person. A call or the switch off cancels nothing.
        public var cancelled = 0
        /// The answers "too many requests" or "overloaded" of the provider: no failure of the person.
        public var busy = 0
    }

    /// What a person of the run's start is now, by the people as the disk has them at this moment.
    enum Subject: Equatable {
        case reads, noRead, gone, unknown
    }

    /// `start` is the people of the run's start, whose ids the run goes by. A person merged into another is gone:
    /// the one who took them in gets the read at the next run. A people store that does not read now says nothing
    /// about anybody: unknown is not false.
    static func subject(_ person: String, start: CoachPeople, now: CoachPeople) -> Subject {
        // A Mac with no people store goes by names, as before.
        if start.isEmpty { return .reads }
        if now.isEmpty { return .unknown }
        guard now.canonical(person) == person, now.name(of: person) != nil else { return .gone }
        return now.notProfiled.contains(person) ? .noRead : .reads
    }

    /// Whether a meeting is still this profile's, as the disk says now: not in a Delete, written, and not marked for
    /// another profile. The small talk runner's rule.
    static func isHere(_ id: String, paths: Paths) -> Bool {
        guard !DeleteLedger.ids(paths).contains(id), let r = try? CallRecord.load(from: paths.callDirectory(id)) else { return false }
        return r.status == .written && r.moveTo == nil
    }

    /// The people whose requests are out at the same time, at most.
    public static let width = 3

    /// One request at a time for a model on this Mac and for a model with a small context: such a model answers
    /// one request after the other, and a second one beside it only waits.
    static func width(llm: any LanguageModel, service: UsageEvent.Service, most: Int = width) -> Int {
        llm is any ContextLimitedModel || service == .local ? 1 : max(1, most)
    }

    /// Two failures with no reply between them, in the order the answers arrive, end the run: the provider does not
    /// answer, and the people left stay due.
    static let failuresInARow = 2
    /// Two answers "too many requests" or "overloaded" with no reply between them end the run, with no failure of
    /// anybody: the next run starts fresh.
    static let busyInARow = 2
    /// The room left of a yes is kept in hundredths of a cent, rounded down: a request that fits exactly still fits.
    static let roomSlack = 0.000_1

    /// The one log line when the rewrites stop at their cap: counts only.
    static func capLine(due: Int, room: PersonReadBacklog.Room) -> String {
        let left = switch room {
        case .unlimited: "no limit"
        case .dollars(let d): String(format: "$%.2f left", d)
        case .people(let n): "\(n) \(n == 1 ? "person" : "people") left"
        }
        return "Person read: the rewrites are at their cap for \(Int(PersonReadBacklog.rewriteDays)) days, \(due) due, \(left)"
    }

    /// What came back for one person.
    enum Reply: Sendable {
        case read(PersonReadResult)
        case failed(String)
        /// "Too many requests" or "overloaded".
        case busy
        /// The run's own task was cancelled before this one's answer.
        case cancelled
    }

    /// What the run does about the next person.
    enum Step {
        /// Not a person of this run any more.
        case skip
        /// Not beside the requests that are out: asked again after the next answer.
        case wait
        case stop(String)
        /// The pack cannot hold a pattern: noted, with no request.
        case none(PersonReadLedger.Entry, first: Bool)
        case send(PersonReadEvidence, PersonReadLedger.Entry, full: Double, first: Bool)
    }

    /// The pack of a person who waits at a cap for an answer. The run reads the meetings and the coach's memory
    /// again at each try; while both are as they were, the pack of before is the pack of now.
    struct Held {
        private var last: (person: String, gone: Set<String>, memory: CoachProfile, pack: PersonReadEvidence)?

        mutating func pack(of person: String, gone: Set<String>, memory: CoachProfile, make: () -> PersonReadEvidence?) -> PersonReadEvidence? {
            if let last, last.person == person, last.gone == gone, last.memory == memory { return last.pack }
            last = make().map { (person, gone, memory, $0) }
            return last?.pack
        }

        mutating func clear() { last = nil }
    }

    /// What the run keeps of a request that is out.
    struct Sent {
        var isFirst: Bool
        var entry: PersonReadLedger.Entry
        /// The meetings of the pack.
        var calls: [String]
    }

    /// `spent(since)`: the coach's dollars in the usage log from a time on. `save`: how the app saves a read through
    /// its one writer of the coach's memory; nil saves to the folder here. `facts`: the app's rows of history.
    /// `isLive` and `isOn` are asked before each person, and before the second try after a reply that was cut off:
    /// with a call or the coach turned off no new request starts, and the next run goes on with the next person.
    /// The requests that are out run to their end and are saved as any answer: the provider bills a request that
    /// is cancelled, so a cancel would only throw its price away. Only a run whose own task is cancelled ends its
    /// requests. `progress` gets the first round's count at its start and after each person.
    ///
    /// A run can take many minutes, so it reads the people and the meetings again before each person and before each
    /// save: a person who went away or keeps no read since the start is not asked, a meeting that left is not in
    /// the pack, and a read that came back for such a person or from such a meeting is not saved.
    ///
    /// The money with several requests out: `PersonReadFlight`. How many are out, the failures in a row, and a
    /// provider with no room: `PersonReadLane`.
    public static func run(llm: any LanguageModel, paths: Paths, owner: String, model: String, service: UsageEvent.Service, facts: [MeetingFacts]? = nil,
                           perRun: Int = PersonReadBacklog.perRun, width: Int = PersonReadRun.width,
                           now: @escaping @Sendable () -> Date = Date.init,
                           spent: @escaping @Sendable (Date) -> Double, isLive: @escaping @Sendable () async -> Bool,
                           isOn: @escaping @Sendable () async -> Bool = { true },
                           progress: (@Sendable (PersonReadBacklog.Progress) async -> Void)? = nil,
                           save: (@Sendable (_ name: String, _ brief: PersonBrief) async throws -> Void)? = nil) async -> Outcome {
        var out = Outcome()
        if await isLive() { out.stopped = "a call"; return out }
        var context = PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: facts)
        var profile = CoachProfile.peek(in: paths.coach)
        var ledger = PersonReadLedger.load(from: paths.coach)
        let candidates = PersonReadBacklog.due(context: context, profile: profile, ledger: ledger, now: now())
        var estimate = PersonReadBacklog.estimate(candidates: candidates, context: context, profile: profile, model: model, service: service, now: now())
        estimate.retrying = PersonReadBacklog.retrying(context: context, profile: profile, ledger: ledger, now: now())
        out.estimate = estimate
        out.decision = PersonReadBacklog.decide(ledger: ledger, estimate: estimate, now: now())
        out.offer = estimate.offer
        out.yesGives = estimate.offer.dollars
        if case .wait(let wait) = out.decision { out.note = wait.text }

        var firsts: Int?, dollars: Double?
        switch out.decision {
        case .write(let d, let people): (dollars, firsts) = (d, people ?? Int.max)
        case .wait, .done: firsts = ledger.firstRoundDone ? Int.max : 0
        }
        let price = PersonReadBacklog.price(service: service, model: model)
        let writer = PersonReadWriter(llm: llm)
        let phase = PersonaBudget.second(now())
        let flight = PersonReadFlight(dollars: dollars, spent: { spent(phase) })
        var lane = PersonReadLane(width: Self.width(llm: llm, service: service, most: width))
        let place = Dictionary(candidates.enumerated().map { ($1.person, $0) }) { first, _ in first }
        var left = firsts ?? 0, firstTried = 0, rewrites = 0, changed = false
        // The dollars of the run that the ledger has: each answer adds what was spent since the answer before it.
        var counted = 0.0
        var sent: [Int: Sent] = [:], asked: Set<String> = [], held = Held()
        let round = left > 0 ? PersonReadBacklog.progress(candidates: candidates, ledger: ledger, retrying: estimate.retrying) : nil
        out.progress = round
        if let round { await progress?(round) }

        // What the ledger keeps of one person, read again before the save: a yes in Settings during a request
        // must not be lost. `went`: a request went. `counts`: the person is one of the round's count of people, or
        // one rewrite. `done`: a step of the round.
        func note(_ candidate: PersonReadBacklog.Candidate, first isFirst: Bool, entry: PersonReadLedger.Entry?, dollars: Double, went: Bool, counts: Bool,
                  done: Bool) async {
            var entry = entry
            if isFirst, done { firstTried += 1 }
            ledger = PersonReadLedger.load(from: paths.coach)
            if entry?.result == .failed {
                let before = ledger.people[candidate.person]
                entry?.failures = (before?.result == .failed ? before?.failures ?? 1 : 0) + 1
            }
            if let entry { ledger.people[candidate.person] = entry }
            if isFirst {
                ledger.spent += dollars
                if counts, let people = ledger.approval?.people { ledger.approval?.people = max(0, people - 1) }
                if went, counts { ledger.firstPeople += 1 }
            } else if went, counts || dollars > 0 {
                ledger.note(rewrite: dollars, at: now())
            }
            ledger.save(to: paths.coach)
            if isFirst, done, let round {
                let step = PersonReadBacklog.Progress(done: min(round.of, round.done + firstTried), of: round.of)
                out.progress = step
                await progress?(step)
            }
        }

        // Before a person: the call, the switch, the people and the meetings as they are now, and the cap with the
        // requests that are out.
        func prepare(_ index: Int) async -> Step {
            let candidate = candidates[index]
            let isFirst = candidate.due == .first && !ledger.firstRoundDone
            if isFirst, left <= 0 { return .skip }
            // The first round has no limit of people for a run; a rewrite has.
            if !isFirst, rewrites >= perRun { return .skip }
            if await isLive() { return .stop("a call") }
            guard await isOn() else { return .stop("the coach is off") }
            // The people as they are now: "Keep a read" may be off for this person since the start, or the person
            // deleted or merged.
            switch subject(candidate.person, start: context.saved, now: CoachPeople.read(paths: paths)) {
            case .reads: break
            case .noRead, .gone:
                changed = true
                return .skip
            case .unknown:
                return .stop("the people could not be read")
            }
            // The dollars of each kind go to its own cap: a rewrite waits for the first round's requests.
            if !isFirst, sent.values.contains(where: \.isFirst) { return .wait }
            // The meetings as they are now, and what the owner said since the start ("Not right", a confirmed fact).
            let gone = Set(context.readCalls(of: candidate.person).filter { !isHere($0, paths: paths) })
            if !gone.isEmpty { changed = true }
            let memory = CoachProfile.peek(in: paths.coach)
            let pack = held.pack(of: candidate.person, gone: gone, memory: memory) {
                PersonReadEvidence.build(person: candidate.person, context: context, profile: memory, gone: gone)
            }
            guard let evidence = pack else { return .skip }
            let entry = PersonReadLedger.Entry(date: now(), calls: candidate.bar.calls - gone.count, result: .tooFew)
            guard evidence.canStand else {
                if isFirst { left -= 1 }
                return .none(entry, first: isFirst)
            }
            let t = PersonReadBacklog.tokens(evidence)
            // The room that a request must find in the cap of the yes: a reply can be twice the estimate's. While
            // it is out, it keeps the room of a reply of the whole output limit.
            let full = PersonReadBacklog.capCost(input: t.input, price: price.cost)
            let worst = PersonReadBacklog.worstCost(input: t.input, price: price.cost)
            let before: Double
            if isFirst {
                guard let spent = await flight.startFirst(candidate.person, full: full, worst: worst) else {
                    return lane.flying.isEmpty ? .stop("the cap") : .wait
                }
                (before, left) = (spent, left - 1)
            } else {
                // A read outside the first round has no yes of its own: the 30 days have their cap.
                let room = PersonReadBacklog.rewriteRoom(ledger: ledger, priceKnown: price.known, free: service == .local, now: now())
                guard let spent = await flight.startRewrite(candidate.person, cost: price.cost(t.input, t.output), worst: worst, room: room) else {
                    guard lane.flying.isEmpty else { return .wait }
                    // The people stay due.
                    let due = candidates[index...].filter { !($0.due == .first && !ledger.firstRoundDone) }.count
                    Log.info(capLine(due: due, room: room))
                    return .stop("the cap of the rewrites")
                }
                (before, rewrites) = (spent, rewrites + 1)
            }
            held.clear()
            // With nobody out, the dollars of the ledger count from here, as with one request at a time.
            if lane.flying.isEmpty { counted = before }
            return .send(evidence, entry, full: full, first: isFirst)
        }

        // After an answer, in the order the answers arrive: the one place that decides, saves, and writes the ledger.
        func land(_ index: Int, _ reply: Reply) async {
            guard let was = sent.removeValue(forKey: index) else { return }
            let candidate = candidates[index]
            await flight.land(candidate.person)
            let total = spent(phase), dollars = max(0, total - counted)
            counted = total
            var entry: PersonReadLedger.Entry? = was.entry
            var counts = true, done = true
            switch reply {
            case .read(let result):
                lane.land(candidate.person, .reply)
                out.requests += result.requests
                // Counts and kinds only, never a name or a word of a point.
                Log.info("Person read: \(result.logLine)")
                guard let brief = result.brief else { break }
                // The request took a while. A read of a person who went away or keeps no read now, or one written
                // from a meeting that left meanwhile, is not saved: nothing of it is noted, so the person is due
                // again when they are a subject, with the meetings that are here.
                let after = CoachPeople.read(paths: paths)
                let still = subject(candidate.person, start: context.saved, now: after)
                let lost = was.calls.filter { !isHere($0, paths: paths) }.count
                if still != .reads || lost > 0 {
                    // Counts and kinds only.
                    Log.info("Person read: 1 read not saved, \(still == .reads ? "\(lost) of its meetings left" : still == .noRead ? "the person keeps no read now" : still == .gone ? "the person is gone" : "the people could not be read")")
                    out.notSaved += 1
                    changed = true
                    entry = nil
                    if still == .unknown, out.stopped == nil { out.stopped = "the people could not be read" }
                    break
                }
                do {
                    // The person's name of now: a rename during the request must not make a second note.
                    let name = after.name(of: candidate.person) ?? candidate.name
                    if let save {
                        try await save(name, brief)
                    } else {
                        var fresh = try CoachProfile.load(from: paths.coach)
                        fresh.setBrief(brief, for: name, people: after.isEmpty ? context.saved : after)
                        try fresh.save(to: paths.coach)
                    }
                    // The count of who still waits for a first read, at the end of the run, reads this copy.
                    profile.setBrief(brief, for: candidate.name, people: context.saved)
                    entry?.result = .written
                    out.written += 1
                } catch {
                    Log.error("A person's read failed: \(error)")
                    lane.fail()
                    entry?.result = .failed
                    out.failed += 1
                }
            case .failed(let why):
                Log.error("A person's read failed: \(why)")
                lane.land(candidate.person, .failed)
                entry?.result = .failed
                out.failed += 1
            case .busy:
                // No failure of the person, and nothing of the round's count: the provider did not take the request.
                let again = lane.land(candidate.person, .busy)
                Log.info("Person read: the provider had no room for 1 request; 1 request at a time from now on, the person is tried again \(again ? "in this run" : "at the next run")")
                out.busy += 1
                (entry, counts, done) = (nil, false, false)
                if was.isFirst { left += 1 } else { rewrites -= 1 }
            case .cancelled:
                // No failure of the person either, and no request of the round's count. What the request cost
                // until it ended counts.
                lane.land(candidate.person, .cancelled)
                Log.info("Person read: 1 request cancelled, nothing saved")
                out.cancelled += 1
                (entry, counts, done) = (nil, false, false)
            }
            await note(candidate, first: was.isFirst, entry: entry, dollars: dollars, went: true, counts: counts, done: done)
            if let end = lane.end, out.stopped == nil { out.stopped = end == .busy ? "the provider is busy" : "an error" }
        }

        await withTaskGroup(of: (Int, Reply).self) { group in
            var next = 0
            while true {
                // The run's own task was cancelled: its requests end with it, and no new one starts.
                if Task.isCancelled, out.stopped == nil { out.stopped = "the run was cancelled" }
                starts: while out.stopped == nil, lane.mayStart {
                    // A person whom the provider had no room for goes before the next person.
                    let again = lane.nextAgain.flatMap { place[$0] }
                    guard let index = again ?? (next < candidates.count ? next : nil) else { break }
                    let step = await prepare(index)
                    if case .wait = step { break starts }
                    if again == nil { next += 1 } else { lane.drop(candidates[index].person) }
                    let candidate = candidates[index]
                    switch step {
                    case .skip, .wait: break
                    case .stop(let why): out.stopped = why
                    case .none(let entry, let isFirst):
                        await note(candidate, first: isFirst, entry: entry, dollars: 0, went: false, counts: true, done: true)
                    case .send(let evidence, let entry, let full, let isFirst):
                        lane.start(candidate.person)
                        sent[index] = Sent(isFirst: isFirst, entry: entry, calls: evidence.conversations.map(\.call.id))
                        if asked.insert(candidate.person).inserted { out.tried += 1 }
                        let person = candidate.person, at = now()
                        group.addTask {
                            do {
                                // A reply that was cut off is paid for. One more request is a new request: none
                                // with a call or the switch off, and only when it fits in the cap with what is
                                // spent and what the others that are out may cost. Else the person is failed for
                                // now.
                                let result = try await writer.read(evidence, now: at, secondTry: {
                                    if await isLive() { return false }
                                    guard await isOn() else { return false }
                                    return await flight.secondTry(person, full: full, first: isFirst)
                                })
                                // An answer that comes after the run's task was cancelled is not saved.
                                return (index, Task.isCancelled ? .cancelled : .read(result))
                            } catch {
                                if Task.isCancelled || error is CancellationError { return (index, .cancelled) }
                                return (index, PersonReadWriter.isBusy(error) ? .busy : .failed("\(error)"))
                            }
                        }
                    }
                }
                // A call or the switch off stops only the starts: the requests that are out run to their end.
                guard !lane.flying.isEmpty, let (index, reply) = await group.next() else { break }
                await land(index, reply)
            }
        }

        // The first round ends when it had its yes and nobody waits for a first read any more: also nobody whose
        // request failed, who is tried again inside the round, with its yes and its cap.
        ledger = PersonReadLedger.load(from: paths.coach)
        // Who waits is counted from the people and the meetings of now, when the run saw a change of them.
        if changed, out.stopped != "the people could not be read" {
            context = PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: facts)
        }
        if !ledger.firstRoundDone, ledger.approval != nil {
            let waiting = PersonReadBacklog.due(context: context, profile: profile, ledger: ledger, now: now()).filter { $0.due == .first }
            let failed = PersonReadBacklog.retrying(context: context, profile: profile, ledger: ledger, now: now())
            if waiting.isEmpty, failed == 0 {
                ledger.firstRoundDone = true
                ledger.save(to: paths.coach)
                out.decision = .done
                out.note = nil
            } else {
                // The row of Settings for the people who still wait, priced for them alone: the cap, a count of
                // people that is used up, or a request that failed.
                var rest = PersonReadBacklog.estimate(candidates: waiting, context: context, profile: profile, model: model, service: service, now: now())
                rest.retrying = failed
                var next = PersonReadBacklog.decide(ledger: ledger, estimate: rest, now: now())
                if out.stopped == "the cap", let cap = ledger.approval?.cap {
                    next = .wait(.capReached(people: rest.people, spent: ledger.spent, cap: cap))
                } else if case .write = next, failed > 0 {
                    next = .wait(.retry(people: rest.people + failed))
                }
                if case .wait(let wait) = next {
                    out.decision = next
                    out.note = wait.text
                    out.estimate = rest
                    out.offer = rest.offer
                    out.yesGives = rest.offer.dollars
                }
            }
        }
        return out
    }
}

extension Array {
    /// Nil for an empty list: an optional list of the memory is written only when it holds something.
    var nonEmpty: [Element]? { isEmpty ? nil : self }
}
