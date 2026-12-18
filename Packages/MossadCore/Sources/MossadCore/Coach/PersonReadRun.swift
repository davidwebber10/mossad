import Foundation

/// What the person's page shows in place of the coach's read.
public enum PersonReadStatus: Equatable, Sendable {
    case read(PersonBrief)
    /// "Mossad needs more calls with Sam for a read: 3 of 5".
    case needsMore(String)
    /// Over the bar, and the read in the style of now is not written yet.
    case reading(String)

    /// `bar`: nil for a person with no read call. `brief`: the person's read as the memory has it, in any style.
    public static func of(first: String, bar: PersonReadBar?, brief: PersonBrief?) -> PersonReadStatus {
        if let brief, brief.shows(ofOwner: false) { return .read(brief) }
        let bar = bar ?? PersonReadBar(calls: 0, days: 0, talkSeconds: 0)
        if let line = bar.line(first: first) { return .needsMore(line) }
        return .reading("The coach is reading your calls with \(first).")
    }

    public var line: String? {
        switch self {
        case .read: nil
        case .needsMore(let line), .reading(let line): line
        }
    }
}

extension CoachProfile {
    /// The owner's "Not right" on a point of a person's read: the point goes, with each advice point that rests
    /// on it, and its words are kept where "Not true" lives (a rejected question about the person), so the next
    /// read is told never to write it again and code drops it if it comes back. False when the read has no such point.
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
        for text in gone {
            var q = CoachQuestion(statement: text, kind: .preference, evidence: "", callID: nil, at: nil, asked: now)
            q.status = .rejected
            q.person = person
            q.personName = name
            q.about = name
            if !questions.contains(where: { $0.key == q.key && $0.status == .rejected }) { questions.append(q) }
        }
        return true
    }
}

/// One run of the reads in the app: up to 3 people, the first round only after the owner's yes, never while a
/// call records. The cost is the coach's, with no call.
public enum PersonReadRun {
    public struct Outcome: Sendable, Equatable {
        /// The people whose requests went, and the reads that were saved.
        public var tried = 0
        public var written = 0
        public var requests = 0
        public var decision: PersonReadBacklog.Decision = .done
        public var estimate: PersonReadBacklog.Estimate?
        /// The line for Settings > Coach while the first round waits, and what a yes would give.
        public var note: String?
        public var yesGives: Double?
        public var stopped: String?
    }

    /// `spent(since)`: the coach's dollars in the usage log from a time on. `save`: how the app saves a read through
    /// its one writer of the coach's memory; nil saves to the folder here. `facts`: the app's rows of history.
    public static func run(llm: any LanguageModel, paths: Paths, owner: String, model: String, service: UsageEvent.Service, facts: [MeetingFacts]? = nil,
                           perRun: Int = PersonReadBacklog.perRun, now: @escaping @Sendable () -> Date = Date.init,
                           spent: @escaping @Sendable (Date) -> Double, isLive: @escaping @Sendable () async -> Bool,
                           save: (@Sendable (_ name: String, _ brief: PersonBrief) async throws -> Void)? = nil) async -> Outcome {
        var out = Outcome()
        if await isLive() { out.stopped = "a call"; return out }
        let context = PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: facts)
        var profile = CoachProfile.peek(in: paths.coach)
        var ledger = PersonReadLedger.load(from: paths.coach)
        let candidates = PersonReadBacklog.due(context: context, profile: profile, ledger: ledger, now: now())
        let estimate = PersonReadBacklog.estimate(candidates: candidates, context: context, profile: profile, model: model, service: service, now: now())
        out.estimate = estimate
        out.decision = PersonReadBacklog.decide(ledger: ledger, estimate: estimate, now: now())
        out.yesGives = PersonReadBacklog.yesGives(estimate: estimate.dollars)
        if case .wait(let wait) = out.decision { out.note = wait.text }

        var firsts: Int?, dollars: Double?
        switch out.decision {
        case .write(let d, let people): (dollars, firsts) = (d, people ?? Int.max)
        case .wait, .done: firsts = ledger.firstRoundDone ? Int.max : 0
        }
        let price = PersonReadBacklog.price(service: service, model: model)
        let writer = PersonReadWriter(llm: llm)
        let phase = PersonaBudget.second(now())
        var left = firsts ?? 0, firstTried = 0

        for candidate in candidates where out.tried < perRun {
            let isFirst = candidate.due == .first && !ledger.firstRoundDone
            if isFirst, left <= 0 { continue }
            if await isLive() { out.stopped = "a call"; break }
            guard let evidence = PersonReadEvidence.build(person: candidate.person, context: context, profile: profile, now: now()) else { continue }
            var entry = PersonReadLedger.Entry(date: now(), calls: candidate.bar.calls, result: .tooFew)
            let base = spent(phase)
            if evidence.canStand {
                if isFirst, let dollars {
                    let t = PersonReadBacklog.tokens(evidence)
                    guard base + price.cost(t.input, t.output) <= dollars else { out.stopped = "the cap"; break }
                }
                out.tried += 1
                do {
                    let result = try await writer.read(evidence, now: now())
                    out.requests += result.requests
                    // Counts and kinds only, never a name or a word of a point.
                    Log.info("Person read: \(result.logLine)")
                    if let brief = result.brief {
                        if let save {
                            try await save(candidate.name, brief)
                        } else {
                            var fresh = try CoachProfile.load(from: paths.coach)
                            fresh.setBrief(brief, for: candidate.name, people: context.saved)
                            try fresh.save(to: paths.coach)
                        }
                        // The next person's check against other people's points reads this read too.
                        profile.setBrief(brief, for: candidate.name, people: context.saved)
                        entry.result = .written
                        out.written += 1
                    }
                } catch {
                    Log.error("A person's read failed: \(error)")
                    entry.result = .failed
                    out.stopped = "an error"
                }
            }
            if isFirst {
                left -= 1
                firstTried += 1
            }
            // Read again before the save: a yes in Settings during a request must not be lost.
            ledger = PersonReadLedger.load(from: paths.coach)
            ledger.people[candidate.person] = entry
            if isFirst {
                ledger.spent += max(0, spent(phase) - base)
                if let people = ledger.approval?.people { ledger.approval?.people = max(0, people - 1) }
            }
            ledger.save(to: paths.coach)
            if out.stopped != nil { break }
        }

        // The first round ends when it had its yes and nobody waits for a first read any more.
        if !ledger.firstRoundDone, ledger.approval != nil {
            let waiting = PersonReadBacklog.due(context: context, profile: profile, ledger: ledger, now: now()).filter { $0.due == .first }
            if waiting.isEmpty {
                ledger = PersonReadLedger.load(from: paths.coach)
                ledger.firstRoundDone = true
                ledger.save(to: paths.coach)
                out.decision = .done
                out.note = nil
            }
        }
        if out.stopped == "the cap", let cap = ledger.approval?.cap {
            let wait = PersonReadBacklog.Wait.capReached(people: max(0, estimate.people - firstTried), spent: ledger.spent, cap: cap)
            out.decision = .wait(wait)
            out.note = wait.text
        }
        return out
    }
}
