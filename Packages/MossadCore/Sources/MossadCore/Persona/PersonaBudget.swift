import Foundation

/// One budget for each read of an older call: the first fill, a call that is due again after a change (a voice
/// named, a prompt of a later build), and a person's calls after "Keep a read" is on again. A new call is not in it:
/// it gets the usual step, about a cent, also when the budget is used up.
///
/// The rules, all here and tested:
/// - The budget is $1 in each 30 days, across launches: the spends are kept on disk with their dates. A rename
///   costs nothing, because the stamp of a call holds ids, not names.
/// - The first fill starts only when its estimate fits the budget. Above it, or with a price that is not known,
///   nothing is sent until the owner's yes in Settings > Coach.
/// - The owner's yes holds for 30 days and for that model only. With a known price it gives a cap (the estimate and
///   a quarter, $5 at most); with an unknown price it gives a number of calls.
/// - The fill is done only when no older call is due. A call that is left out for good is not due.
public struct PersonaBudget: Codable, Equatable, Sendable {
    static let fileName = "_budget.json"
    public static let cap = 1.0
    public static let windowDays = 30.0
    public static let maxApprovedCap = 5.0

    public struct Spend: Codable, Equatable, Sendable {
        public var date: Date
        public var dollars: Double
        public var calls: Int
    }

    public struct Approval: Codable, Equatable, Sendable {
        public var date: Date
        public var model: String
        /// Dollars, with a known price.
        public var cap: Double?
        /// Calls left, with an unknown price.
        public var calls: Int?
        /// The prompt version it was given for: a yes for one read of the older calls is no yes for the next. Nil in a
        /// file of an earlier build: version 1.
        public var prompt: Int?
    }

    /// Why older calls wait, for the one line in Settings > Coach.
    public enum Wait: Equatable, Sendable {
        /// The people do not have their ids yet: nothing to say to the owner.
        case people
        case overEstimate(calls: Int, dollars: Double)
        case unknownPrice(calls: Int, model: String)
        case capReached(calls: Int, spent: Double, cap: Double)

        /// The line, or nil when there is nothing to tell.
        public var text: String? {
            switch self {
            case .people: nil
            case .overEstimate(let calls, let dollars):
                String(format: "Reading your %d older calls once would cost about $%.2f, more than the $%.2f that Mossad spends by itself in 30 days.", calls, dollars, PersonaBudget.cap)
            case .unknownPrice(let calls, let model):
                "Mossad does not know the price of \(model), so it does not read your \(calls) older calls by itself."
            case .capReached(let calls, let spent, let cap):
                String(format: "%d older calls wait: $%.2f of $%.2f for older calls in 30 days is spent. New calls are still read.", calls, spent, cap)
            }
        }
    }

    public enum Decision: Equatable, Sendable {
        /// No older call is due.
        case done
        /// Read older calls: within these dollars (nil: no dollar limit, a free model or the owner's count) and this
        /// many calls at most (nil: no count).
        case read(dollars: Double?, calls: Int?)
        case wait(Wait)
    }

    public var spends: [Spend] = []
    public var approval: Approval?
    /// The first fill passed its estimate once, with this model: later older calls only need room in the budget.
    /// Another model starts again from its estimate.
    public var started = false
    public var startedModel: String?
    /// The prompt version of that start: a later prompt reads the older calls again, and that read starts again
    /// from its estimate. Nil in a file of an earlier build: version 1.
    public var startedPrompt: Int?

    /// A new call is one that ended in the last 7 days: a lost ledger, a time with the reads off, or a switch on again
    /// never makes a year of calls new. Older calls draw on the budget.
    public static let newDays = 7.0

    /// What one yes adds on top of the spend of 30 days: the estimate and a quarter, $1 at least and $5 at most.
    public static func yesGives(estimate: Double) -> Double {
        min(maxApprovedCap, max(cap, (estimate * 1.25 * 100).rounded(.up) / 100))
    }

    public init() {}

    /// The usage log keeps whole seconds: a start in the same second as a request must count that request.
    public static func second(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970).rounded(.down)) }

    public func spent(now: Date) -> Double {
        spends.filter { now.timeIntervalSince($0.date) < Self.windowDays * 86_400 }.reduce(0) { $0 + $1.dollars }
    }

    /// The owner's yes, when it is for this model and still holds.
    public func approval(for model: String, now: Date) -> Approval? {
        guard let a = approval, a.model == model, (a.prompt ?? 1) == PersonaExtractor.promptVersion,
              now.timeIntervalSince(a.date) < Self.windowDays * 86_400 else { return nil }
        return a
    }

    /// What to do about older calls. `price` is nil when the model is free (on the Mac or the owner's server); `known`
    /// is false when a cloud model has no list price.
    /// `request` is the worst cost of one request: a room smaller than that is no room.
    public func decide(backlog: Int, estimate: Double, priceKnown: Bool, free: Bool, model: String, referencesReady: Bool, now: Date, request: Double = 0) -> Decision {
        guard backlog > 0 else { return .done }
        guard referencesReady else { return .wait(.people) }
        if free { return .read(dollars: nil, calls: nil) }
        let yes = approval(for: model, now: now)
        guard priceKnown else {
            if let left = yes?.calls, left > 0 { return .read(dollars: nil, calls: left) }
            return .wait(.unknownPrice(calls: backlog, model: model))
        }
        let cap = max(Self.cap, yes?.cap ?? 0)
        let startedHere = started && startedModel == model && (startedPrompt ?? 1) == PersonaExtractor.promptVersion
        if !startedHere && yes == nil, estimate > cap { return .wait(.overEstimate(calls: backlog, dollars: estimate)) }
        // In cents of a cent, so the same spends give the same room on each launch.
        let left = ((cap - spent(now: now)) * 10_000).rounded(.down) / 10_000
        guard left > 0, left >= request else { return .wait(.capReached(calls: backlog, spent: spent(now: now), cap: cap)) }
        return .read(dollars: left, calls: nil)
    }

    /// A round of older calls cost this much.
    public mutating func record(dollars: Double, calls: Int, model: String, now: Date) {
        started = true
        startedModel = model
        startedPrompt = PersonaExtractor.promptVersion
        if dollars > 0 || calls > 0 { spends.append(Spend(date: now, dollars: dollars, calls: calls)) }
        spends.removeAll { now.timeIntervalSince($0.date) >= Self.windowDays * 86_400 * 2 }
        if let left = approval?.calls { approval?.calls = max(0, left - calls) }
    }

    /// The owner's yes in Settings > Coach.
    /// The yes adds its room on top of what was spent in 30 days, so it always reads more.
    public mutating func approve(model: String, estimate: Double, priceKnown: Bool, backlog: Int, now: Date) {
        approval = priceKnown
            ? Approval(date: now, model: model, cap: spent(now: now) + Self.yesGives(estimate: estimate), calls: nil, prompt: PersonaExtractor.promptVersion)
            : Approval(date: now, model: model, cap: nil, calls: backlog, prompt: PersonaExtractor.promptVersion)
        started = true
        startedModel = model
        startedPrompt = PersonaExtractor.promptVersion
    }

    public static func load(from dir: URL) -> PersonaBudget {
        (try? Data(contentsOf: dir.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.coach.decode(PersonaBudget.self, from: $0) } ?? PersonaBudget()
    }

    public func save(to dir: URL) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try JSONEncoder.coach.encode(self).write(to: dir.appendingPathComponent(Self.fileName), options: .atomic)
        } catch {
            Log.error("The budget of the reads could not be saved: \(error)")
        }
    }
}

/// One run of the persona step in the app: new calls first, with the usual step; then older calls within the
/// budget, newest first; then the sentences, the usual step. Never while a call is recorded.
public enum PersonaBacklog {
    public struct Outcome: Sendable, Equatable {
        public var newCalls = PersonaRunner.Report()
        public var olderCalls = PersonaRunner.Report()
        public var decision: PersonaBudget.Decision = .done
        /// The line for Settings > Coach, or nil.
        public var note: String?
        /// What the owner's yes would add, for the button. Nil with a price that is not known: the yes is a
        /// number of calls then.
        public var yesGives: Double?
        /// What the row offers, for the check of the yes.
        public var offer: YesOffer?
    }

    /// The due calls in two groups: new (from `since`, never read) and older (the rest that is due).
    /// The due calls in two groups: new (never read, ended in the last 7 days and from `since` on) and older (the rest
    /// that is due).
    public static func split(_ records: [CallRecord], ledger: PersonaLedger, since: Date, saved: CoachPeople, owner: String, now: Date) -> (new: [CallRecord], older: [CallRecord]) {
        let due = PersonaRunner.due(records, ledger: ledger, since: nil, saved: saved, owner: owner)
        let from = max(since, now.addingTimeInterval(-PersonaBudget.newDays * 86_400))
        let new = due.filter { $0.start >= since && $0.end >= from && !ledger.wasRead($0.id) }
        let ids = Set(new.map(\.id))
        return (new, due.filter { !ids.contains($0.id) })
    }

    /// `spent(since)` reads the persona spend in the usage log from a time on. `rounds` bounds one run.
    /// `archetypeRead`: what is known of how a person thinks, by person id, for the archetype's request
    /// (`PersonaRunner.run`). `archetypePrice`: the dollars of the archetypes' tokens when the runner asks another
    /// model for them.
    public static func run(runner: PersonaRunner, paths: Paths, owner: String, model: String, service: UsageEvent.Service, since: Date, referencesReady: Bool,
                           archetypePrice: (@Sendable (Int, Int) -> Double)? = nil,
                           callsPerRound: Int = 10, rounds: Int = 30, now: @escaping @Sendable () -> Date = Date.init,
                           spent: @escaping @Sendable (Date) -> Double, isLive: @escaping @Sendable () async -> Bool,
                           archetypeRead: @escaping @Sendable (String) -> [String] = { _ in [] }) async -> Outcome {
        var out = Outcome()
        // Nothing before the people have their ids: a call read before them would be read again after.
        guard referencesReady else { out.decision = .wait(.people); return out }
        let price = PersonaFill.price(service: service, model: model)
        let dir = PersonaStore(paths: paths).directory
        let owner = owner
        func groups() -> (new: [CallRecord], older: [CallRecord]) {
            split(PersonaRunner.records(paths: paths, owner: owner), ledger: PersonaLedger.load(from: dir), since: since, saved: CoachPeople.read(paths: paths), owner: owner,
                  now: now())
        }

        // New calls: the usual step, a cent each, never stopped by the budget of older calls.
        let new = Set(groups().new.map(\.id))
        if !new.isEmpty {
            out.newCalls = await runner.run(since: nil, only: new, callLimit: callsPerRound, writeLimit: 0, isLive: isLive, price: price.cost)
        }

        var budget = PersonaBudget.load(from: dir)
        var older = groups().older
        let estimate = PersonaRunner.estimate(paths: paths, owner: owner, since: nil, only: Set(older.map(\.id)), price: price.cost,
                                              archetypePrice: archetypePrice).dollars
        // The worst cost of one call's request: a room under it is used up, for older calls only.
        let request = price.cost(PersonaRunner.writeInputTokens * 2, PersonaRunner.worstOutputTokens)
        out.offer = offer(model: model, calls: older.count, estimate: estimate, priceKnown: price.known)
        out.yesGives = out.offer?.dollars
        out.decision = budget.decide(backlog: older.count, estimate: estimate, priceKnown: price.known, free: service == .local, model: model,
                                     referencesReady: referencesReady, now: now(), request: request)
        var round = 0
        let phase = PersonaBudget.second(now())
        while case .read(let dollars, let calls) = out.decision, round < rounds, !older.isEmpty {
            round += 1
            if await isLive() { break }
            // Each round's cost is the growth of the log from one start of the phase: rounds in one second count once.
            let base = spent(phase)
            let limit = min(callsPerRound, calls ?? callsPerRound)
            let report = await runner.run(since: nil, only: Set(older.map(\.id)), callLimit: limit, newestFirst: true, writeLimit: 0, isLive: isLive,
                                          canSpend: { cost in dollars.map { spent(phase) - base + cost <= $0 } ?? true }, price: price.cost)
            out.olderCalls.calls += report.calls
            out.olderCalls.handled += report.handled
            out.olderCalls.requests += report.requests
            out.olderCalls.stopped = report.stopped
            // Read again before the save: a yes in Settings during the round must not be lost.
            budget = PersonaBudget.load(from: dir)
            budget.record(dollars: spent(phase) - base, calls: report.handled, model: model, now: now())
            budget.save(to: dir)
            older = groups().older
            out.decision = budget.decide(backlog: older.count, estimate: 0, priceKnown: price.known, free: service == .local, model: model,
                                         referencesReady: referencesReady, now: now(), request: request)
            // A run that took up no call stops: the cap, an error, or a call that started.
            if report.stopped != nil || report.handled == 0 { break }
        }
        if older.isEmpty { out.decision = .done }
        // The row is for the calls that still wait: its yes is for no more than they cost.
        if round > 0, !older.isEmpty {
            let rest = PersonaRunner.estimate(paths: paths, owner: owner, since: nil, only: Set(older.map(\.id)), price: price.cost, archetypePrice: archetypePrice).dollars
            out.offer = offer(model: model, calls: older.count, estimate: rest, priceKnown: price.known)
            out.yesGives = out.offer?.dollars
        }
        let cap = max(PersonaBudget.cap, budget.approval(for: model, now: now())?.cap ?? 0)
        if !older.isEmpty, out.olderCalls.stopped == "the cap" {
            out.decision = .wait(.capReached(calls: older.count, spent: budget.spent(now: now()), cap: cap))
        }

        // For each person the sentences that are due, then the archetype: the usual step, 5 people at most and one
        // person once in 20 hours, and its catch-up for every person. Never stopped by the budget of older calls.
        if !(await isLive()) {
            let write = await runner.run(since: nil, only: [], isLive: isLive, price: price.cost, archetypeRead: archetypeRead)
            out.newCalls.people += write.people
            out.newCalls.archetypes += write.archetypes
            out.newCalls.requests += write.requests
        }
        if case .wait(let w) = out.decision { out.note = w.text }
        return out
    }

    /// The answer to the owner's yes: whether it was saved, and the row of now (its line and its offer) when not.
    public struct Yes: Sendable, Equatable {
        public var saved: Bool
        public var offer: YesOffer
        /// The line of the row of now. Nil when nothing waits.
        public var note: String?
    }

    /// What the row of the older calls offers: with a price that is not known, a number of calls and no dollars.
    static func offer(model: String, calls: Int, estimate: Double, priceKnown: Bool) -> YesOffer {
        YesOffer(model: model, count: calls, dollars: priceKnown ? PersonaBudget.yesGives(estimate: estimate) : nil, free: false)
    }

    /// The owner's yes for the older calls that wait. It is saved only when the offer of now asks for no more than
    /// the row showed (`YesOffer.approves`); else nothing is saved, and the answer is the row of now.
    @discardableResult
    public static func approve(shown: YesOffer, paths: Paths, owner: String, model: String, service: UsageEvent.Service, since: Date,
                               archetypePrice: ((Int, Int) -> Double)? = nil, now: Date = Date()) -> Yes {
        let dir = PersonaStore(paths: paths).directory
        let price = PersonaFill.price(service: service, model: model)
        let older = split(PersonaRunner.records(paths: paths, owner: owner), ledger: PersonaLedger.load(from: dir), since: since, saved: CoachPeople.read(paths: paths),
                          owner: owner, now: now).older
        let estimate = PersonaRunner.estimate(paths: paths, owner: owner, since: nil, only: Set(older.map(\.id)), price: price.cost,
                                              archetypePrice: archetypePrice).dollars
        var budget = PersonaBudget.load(from: dir)
        let offer = offer(model: model, calls: older.count, estimate: estimate, priceKnown: price.known)
        guard shown.approves(offer) else {
            let request = price.cost(PersonaRunner.writeInputTokens * 2, PersonaRunner.worstOutputTokens)
            let decision = budget.decide(backlog: older.count, estimate: estimate, priceKnown: price.known, free: service == .local, model: model, referencesReady: true,
                                         now: now, request: request)
            var note: String?
            if case .wait(let wait) = decision { note = wait.text }
            return Yes(saved: false, offer: offer, note: note)
        }
        budget.approve(model: model, estimate: estimate, priceKnown: price.known, backlog: older.count, now: now)
        budget.save(to: dir)
        return Yes(saved: true, offer: offer, note: nil)
    }
}
