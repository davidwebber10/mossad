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
/// in this one run, one person after the other; the rewrites after it are 3 people for a run. Never while a call
/// records. The cost is the coach's, with no call.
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
        /// "the people could not be read".
        public var stopped: String?
        /// How far the first round is. Nil when no round runs: before the yes, and after the round.
        public var progress: PersonReadBacklog.Progress?
        /// The reads that came back and were not saved: the person went away or keeps no read since the request
        /// went, or a meeting of the pack left.
        public var notSaved = 0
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

    /// Two people in a row whose request fails end the run: the provider does not answer, and the people left stay due.
    static let failuresInARow = 2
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

    /// `spent(since)`: the coach's dollars in the usage log from a time on. `save`: how the app saves a read through
    /// its one writer of the coach's memory; nil saves to the folder here. `facts`: the app's rows of history.
    /// `isLive` and `isOn` are asked before each person: a call or the coach turned off ends the run, and the next
    /// run goes on with the next person. `progress` gets the first round's count at its start and after each person.
    ///
    /// A run can take many minutes, so it reads the people and the meetings again before each person and before each
    /// save: a person who went away or keeps no read since the start is not asked, a meeting that left is not in
    /// the pack, and a read that came back for such a person or from such a meeting is not saved.
    public static func run(llm: any LanguageModel, paths: Paths, owner: String, model: String, service: UsageEvent.Service, facts: [MeetingFacts]? = nil,
                           perRun: Int = PersonReadBacklog.perRun, now: @escaping @Sendable () -> Date = Date.init,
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
        var left = firsts ?? 0, firstTried = 0, rewrites = 0, failures = 0, changed = false
        let round = left > 0 ? PersonReadBacklog.progress(candidates: candidates, ledger: ledger, retrying: estimate.retrying) : nil
        out.progress = round
        if let round { await progress?(round) }

        for (index, candidate) in candidates.enumerated() {
            let isFirst = candidate.due == .first && !ledger.firstRoundDone
            if isFirst, left <= 0 { continue }
            // The first round has no limit of people for a run; a rewrite has.
            if !isFirst, rewrites >= perRun { continue }
            if await isLive() { out.stopped = "a call"; break }
            guard await isOn() else { out.stopped = "the coach is off"; break }
            // The people as they are now: "Keep a read" may be off for this person since the start, or the person
            // deleted or merged.
            switch subject(candidate.person, start: context.saved, now: CoachPeople.read(paths: paths)) {
            case .reads: break
            case .noRead, .gone:
                changed = true
                continue
            case .unknown:
                out.stopped = "the people could not be read"
            }
            if out.stopped != nil { break }
            // The meetings as they are now, and what the owner said since the start ("Not right", a confirmed fact).
            let gone = Set(context.readCalls(of: candidate.person).filter { !isHere($0, paths: paths) })
            if !gone.isEmpty { changed = true }
            let memory = CoachProfile.peek(in: paths.coach)
            guard let evidence = PersonReadEvidence.build(person: candidate.person, context: context, profile: memory, gone: gone) else { continue }
            var entry: PersonReadLedger.Entry? = PersonReadLedger.Entry(date: now(), calls: candidate.bar.calls - gone.count, result: .tooFew)
            let base = spent(phase)
            var sent = false
            if evidence.canStand {
                let t = PersonReadBacklog.tokens(evidence)
                let cost = price.cost(t.input, t.output)
                // The room that a request must find in the cap of the yes: a reply can be twice the estimate's.
                let full = PersonReadBacklog.capCost(input: t.input, price: price.cost)
                if isFirst, let dollars {
                    guard base + full <= dollars + Self.roomSlack else { out.stopped = "the cap"; break }
                }
                // A read outside the first round has no yes of its own: the 30 days have their cap.
                let room = isFirst ? PersonReadBacklog.Room.unlimited : PersonReadBacklog.rewriteRoom(ledger: ledger, priceKnown: price.known, free: service == .local, now: now())
                if !isFirst {
                    // The people stay due.
                    guard room.holds(cost) else {
                        let due = candidates[index...].filter { !($0.due == .first && !ledger.firstRoundDone) }.count
                        Log.info(capLine(due: due, room: room))
                        out.stopped = "the cap of the rewrites"
                        break
                    }
                    rewrites += 1
                }
                out.tried += 1
                sent = true
                do {
                    // A reply that was cut off is paid for. One more request goes only when what this person cost
                    // already and one more full request fit in the cap; else the person is failed for now.
                    let cap = dollars
                    let result = try await writer.read(evidence, now: now(), secondTry: {
                        if isFirst { return cap.map { spent(phase) + full <= $0 + Self.roomSlack } ?? true }
                        return room.holds(max(0, spent(phase) - base) + full)
                    })
                    out.requests += result.requests
                    failures = 0
                    // Counts and kinds only, never a name or a word of a point.
                    Log.info("Person read: \(result.logLine)")
                    if let brief = result.brief {
                        // The request took a while. A read of a person who went away or keeps no read now, or one
                        // written from a meeting that left meanwhile, is not saved: nothing of it is noted, so the
                        // person is due again when they are a subject, with the meetings that are here.
                        let after = CoachPeople.read(paths: paths)
                        let still = subject(candidate.person, start: context.saved, now: after)
                        let lost = evidence.conversations.filter { !isHere($0.call.id, paths: paths) }.count
                        if still != .reads || lost > 0 {
                            // Counts and kinds only.
                            Log.info("Person read: 1 read not saved, \(still == .reads ? "\(lost) of its meetings left" : still == .noRead ? "the person keeps no read now" : still == .gone ? "the person is gone" : "the people could not be read")")
                            out.notSaved += 1
                            changed = true
                            entry = nil
                            if still == .unknown { out.stopped = "the people could not be read" }
                        } else {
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
                        }
                    }
                } catch {
                    Log.error("A person's read failed: \(error)")
                    entry?.result = .failed
                    out.failed += 1
                    failures += 1
                    if failures >= failuresInARow { out.stopped = "an error" }
                }
            }
            if isFirst {
                left -= 1
                firstTried += 1
            }
            // Read again before the save: a yes in Settings during a request must not be lost.
            ledger = PersonReadLedger.load(from: paths.coach)
            if entry?.result == .failed {
                let before = ledger.people[candidate.person]
                entry?.failures = (before?.result == .failed ? before?.failures ?? 1 : 0) + 1
            }
            if let entry { ledger.people[candidate.person] = entry }
            if isFirst {
                ledger.spent += max(0, spent(phase) - base)
                if let people = ledger.approval?.people { ledger.approval?.people = max(0, people - 1) }
                if sent { ledger.firstPeople += 1 }
            } else if sent {
                ledger.note(rewrite: max(0, spent(phase) - base), at: now())
            }
            ledger.save(to: paths.coach)
            if isFirst, let round {
                let step = PersonReadBacklog.Progress(done: min(round.of, round.done + firstTried), of: round.of)
                out.progress = step
                await progress?(step)
            }
            if out.stopped != nil { break }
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
