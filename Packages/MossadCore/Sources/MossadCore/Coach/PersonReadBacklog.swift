import Foundation

/// What this Mac remembers of the reads: when each person's read was last tried and with how many read calls, and
/// the owner's yes to the first round. Ids, counts, and dates only. In the coach's folder, never synced.
public struct PersonReadLedger: Codable, Equatable, Sendable {
    static let fileName = "person-reads.json"

    public enum Result: String, Codable, Sendable {
        case written
        /// Fewer than 2 sections passed, or the pack could not hold a pattern: asked again after 3 more calls.
        case tooFew
        /// The request failed: tried again after a day, and after `PersonReadBacklog.maxFailures` in a row only
        /// after 3 more calls.
        case failed
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var date: Date
        public var calls: Int
        public var result: Result
        /// The requests of this person that failed one after the other. Nil for none, and in a file of before the
        /// count, where a failed entry is one failure.
        public var failures: Int?
    }

    public struct Approval: Codable, Equatable, Sendable {
        public var date: Date
        public var model: String
        /// Dollars for the first round, with a known price.
        public var cap: Double?
        /// People left, with an unknown price.
        public var people: Int?
    }

    /// One read that was written outside the first round, with what its requests cost.
    public struct Rewrite: Codable, Equatable, Sendable {
        public var date: Date
        public var dollars: Double

        public init(date: Date, dollars: Double) {
            self.date = date
            self.dollars = dollars
        }
    }

    public var people: [String: Entry] = [:]
    public var approval: Approval?
    /// The dollars of the first round so far, against the approval's cap.
    public var spent = 0.0
    /// The first round ended: every person who was over the bar then was tried. From then on a read is written
    /// and written again with no question.
    public var firstRoundDone = false
    /// The people whose requests went in the first round.
    public var firstPeople = 0
    /// The reads outside the first round of the last `PersonReadBacklog.rewriteDays`, for their cap.
    public var rewrites: [Rewrite] = []
    /// The portrait step's own lines (`PersonPortraitRun`). Additive: nil in a file of before it.
    public var portraits: PersonPortraitLedger?

    public init() {}

    enum CodingKeys: String, CodingKey { case people, approval, spent, firstRoundDone, firstPeople, rewrites, portraits }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = (try? c.decodeIfPresent([String: Entry].self, forKey: .people)) ?? [:]
        approval = try? c.decodeIfPresent(Approval.self, forKey: .approval)
        spent = (try? c.decodeIfPresent(Double.self, forKey: .spent)) ?? 0
        firstRoundDone = (try? c.decodeIfPresent(Bool.self, forKey: .firstRoundDone)) ?? false
        firstPeople = (try? c.decodeIfPresent(Int.self, forKey: .firstPeople)) ?? 0
        rewrites = (try? c.decodeIfPresent([Rewrite].self, forKey: .rewrites)) ?? []
        portraits = try? c.decodeIfPresent(PersonPortraitLedger.self, forKey: .portraits)
    }

    /// Counts one read outside the first round and lets go of what is older than the cap's days.
    public mutating func note(rewrite dollars: Double, at now: Date) {
        rewrites.removeAll { now.timeIntervalSince($0.date) >= PersonReadBacklog.rewriteDays * 86_400 }
        rewrites.append(Rewrite(date: now, dollars: dollars))
    }

    public static func load(from dir: URL) -> PersonReadLedger {
        (try? Data(contentsOf: dir.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.coach.decode(PersonReadLedger.self, from: $0) } ?? PersonReadLedger()
    }

    public func save(to dir: URL) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try JSONEncoder.coach.encode(self).write(to: dir.appendingPathComponent(Self.fileName), options: .atomic)
        } catch {
            Log.error("The ledger of the reads could not be saved: \(error)")
        }
    }
}

/// Who is due for a read, what the first round costs, and the owner's yes to it. Pure but for `estimate(paths:)`
/// and `approve(paths:)`, which read the profile and send nothing.
public enum PersonReadBacklog {
    public static let moreCalls = 3
    public static let laterDays = 14.0
    public static let laterCalls = 1
    public static let retryHours = 20.0
    public static let perRun = 3
    /// The yes holds this long for its model.
    public static let approvalDays = 30.0
    /// For the estimate, the reply of a person's request with the thinking of a model at high effort: an upper
    /// bound, so the owner's yes is not for less than the round costs. Measured replies were 6,000 to 15,000 tokens.
    public static let outputTokens = 16_000
    /// For the test before a person's request in the first round: a reply of twice the estimate's length must fit
    /// in what is left of the yes. The limit of a reply is `PersonReadWriter.outputLimit`.
    public static let capOutputTokens = 32_000
    /// A person whose request failed this many times one after the other waits for `moreCalls` calls, as after a
    /// try that gave no read: nobody is asked for each day for ever.
    public static let maxFailures = 3
    /// For the estimate, the characters of a request for one token: measured requests had about 2.7.
    public static let charactersPerToken = 2.6

    public enum Due: Equatable, Sendable {
        /// No read in the style of now yet.
        case first
        case again
    }

    /// Whether a person's read is due. `brief`: the person's read of now, in any style. `retryNow`: without the wait
    /// after a failed request, for the question "does somebody of the first round still have no read".
    public static func due(bar: PersonReadBar, brief: PersonBrief?, entry: PersonReadLedger.Entry?, now: Date, retryNow: Bool = false) -> Due? {
        guard bar.isMet else { return nil }
        let current = brief.flatMap { ($0.style ?? 1) >= PersonBrief.currentStyle && $0.shows(ofOwner: false) ? $0 : nil }
        // The last try counts when it is newer than the read: a try that gave no read waits for more calls too.
        let tried = entry.flatMap { e in current.map { e.date > $0.updated } ?? true ? e : nil }
        if let tried {
            switch tried.result {
            case .failed where (tried.failures ?? 1) < maxFailures:
                guard retryNow || now.timeIntervalSince(tried.date) >= retryHours * 3600 else { return nil }
                return current == nil ? .first : .again
            // After `maxFailures` failures in a row the person waits for more calls, as after a try that gave no read.
            case .tooFew, .written, .failed:
                // A written try with no read of now: the read was taken away (a merge, a sync). Write it again.
                if tried.result == .written, current == nil { return .first }
                return bar.calls >= tried.calls + moreCalls ? (current == nil ? .first : .again) : nil
            }
        }
        guard let current else { return .first }
        let more = bar.calls - current.calls
        if more >= moreCalls { return .again }
        if more >= laterCalls, now.timeIntervalSince(current.updated) >= laterDays * 86_400 { return .again }
        return nil
    }

    public struct Candidate: Sendable, Equatable {
        public var person: String
        public var name: String
        public var bar: PersonReadBar
        public var due: Due
    }

    /// The people whose read is due: a first read before a new one, and the person with the most calls first.
    public static func due(context: PersonReadEvidence.Context, profile: CoachProfile, ledger: PersonReadLedger, now: Date, retryNow: Bool = false) -> [Candidate] {
        let saved = context.saved
        return context.people.compactMap { id -> Candidate? in
            guard let name = saved.name(of: id) else { return nil }
            let bar = context.bar(of: id)
            guard let due = due(bar: bar, brief: profile.note(on: name, people: saved)?.value.brief, entry: ledger.people[id], now: now, retryNow: retryNow) else { return nil }
            return Candidate(person: id, name: name, bar: bar, due: due)
        }.sorted { a, b in
            (a.due == .first ? 0 : 1, -a.bar.calls, a.person) < (b.due == .first ? 0 : 1, -b.bar.calls, b.person)
        }
    }

    /// The people whose request failed and who wait for their next try with no read of now. While there is one,
    /// the first round is not done: its yes and its cap are theirs too.
    public static func retrying(context: PersonReadEvidence.Context, profile: CoachProfile, ledger: PersonReadLedger, now: Date) -> Int {
        let waits = Set(due(context: context, profile: profile, ledger: ledger, now: now).map(\.person))
        return due(context: context, profile: profile, ledger: ledger, now: now, retryNow: true).filter { $0.due == .first && !waits.contains($0.person) }.count
    }

    // MARK: The estimate

    public struct Estimate: Sendable, Equatable {
        /// The people of the first round.
        public var people: Int
        public var inputTokens: Int
        public var outputTokens: Int
        public var dollars: Double
        /// False for a cloud model with no list price.
        public var priceKnown: Bool
        /// A model on this Mac or on the owner's own server.
        public var free: Bool
        public var model: String
        /// What the test before a request asks for over the estimate of that request (`capOutputTokens`): of the
        /// person with the largest. The yes gives at least the estimate and this, so a round of one person can start.
        public var headroom = 0.0
        /// The people of the round whose request failed and who are not due again yet.
        public var retrying = 0

        /// What the row of Settings > Coach offers for this estimate, and what its yes is checked against.
        public var offer: YesOffer {
            YesOffer(model: model, count: people, dollars: free || !priceKnown ? nil : PersonReadBacklog.yesGives(estimate: dollars, headroom: headroom), free: free)
        }
    }

    /// The dollars of a request's tokens for the coach's model, and whether the price is known.
    public static func price(service: UsageEvent.Service, model: String) -> (known: Bool, cost: @Sendable (Int, Int) -> Double) {
        let cost: @Sendable (Int, Int) -> Double = { input, output in
            Pricing.cost(UsageEvent(date: Date(), callID: nil, service: service, purpose: .coach, model: model, inputTokens: input, outputTokens: output))
        }
        return (Pricing.knowsPrice(service: service, model: model), cost)
    }

    /// The tokens of one person's request, from the pack as it would be sent.
    static func tokens(_ e: PersonReadEvidence) -> (input: Int, output: Int) {
        let request = PersonReadPrompt.writerSystem.count + PersonReadPrompt.writerUser(e.fitted(to: PersonReadEvidence.packCharacters)).count
        return (Int((Double(request) / charactersPerToken).rounded(.up)), outputTokens)
    }

    /// What the first round would cost, from the packs as they are. No request.
    public static func estimate(candidates: [Candidate], context: PersonReadEvidence.Context, profile: CoachProfile, model: String, service: UsageEvent.Service,
                                now: Date) -> Estimate {
        let price = price(service: service, model: model)
        var requests: [(input: Int, output: Int)] = []
        for c in candidates where c.due == .first {
            guard let e = PersonReadEvidence.build(person: c.person, context: context, profile: profile), e.canStand else { continue }
            requests.append(tokens(e))
        }
        return Estimate(people: requests.count, inputTokens: requests.reduce(0) { $0 + $1.input }, outputTokens: requests.reduce(0) { $0 + $1.output },
                        dollars: dollars(of: requests, price: price.cost), priceKnown: price.known, free: service == .local, model: model,
                        headroom: requests.map { capCost(input: $0.input, price: price.cost) - price.cost($0.input, $0.output) }.max() ?? 0)
    }

    /// What the test before a person's request in the first round asks room for: the request with a reply of
    /// `capOutputTokens`.
    static func capCost(input: Int, price: (Int, Int) -> Double) -> Double { price(input, capOutputTokens) }

    /// The most that one request can cost: a reply of the whole output limit. What a request that is out keeps of
    /// a cap while other requests start beside it.
    static func worstCost(input: Int, price: (Int, Int) -> Double) -> Double { price(input, PersonReadWriter.outputLimit) }

    /// The dollars of several requests. Each is priced by itself: a model can price a request by the length of its
    /// own prompt (Haiku 5.5), so the tokens of all requests are never priced as one long prompt.
    static func dollars(of requests: [(input: Int, output: Int)], price: (Int, Int) -> Double) -> Double {
        requests.reduce(0) { $0 + price($1.input, $1.output) }
    }

    // MARK: The owner's yes

    public enum Wait: Equatable, Sendable {
        case needsYes(people: Int, dollars: Double, model: String)
        case free(people: Int, model: String)
        case unknownPrice(people: Int, model: String)
        case capReached(people: Int, spent: Double, cap: Double)
        /// The round has its yes, and people whose request failed still have no read.
        case retry(people: Int)

        /// The line for Settings > Coach.
        public var text: String {
            switch self {
            case .needsYes(let people, let dollars, let model):
                String(format: "Mossad can write a read of how %@ think%@, from the calls it already read. Once, with %@, that costs about $%.2f.",
                       people == 1 ? "1 person" : "\(people) people", people == 1 ? "s" : "", model, dollars)
            case .free(let people, let model):
                "Mossad can write a read of how \(people == 1 ? "1 person thinks" : "\(people) people think"), from the calls it already read, with \(model)."
            case .unknownPrice(let people, let model):
                "Mossad can write a read of how \(people == 1 ? "1 person thinks" : "\(people) people think"). It does not know the price of \(model)."
            case .capReached(let people, let spent, let cap):
                String(format: "%@ still wait%@ for a read: $%.2f of the $%.2f you agreed to is spent.", people == 1 ? "1 person" : "\(people) people",
                       people == 1 ? "s" : "", spent, cap)
            case .retry(let people):
                "\(people == 1 ? "1 person still waits" : "\(people) people still wait") for a read: a request failed. The coach tries again within a day."
            }
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Nobody waits for a first read.
        case done
        /// Write: within these dollars (nil: no dollar limit) and for this many people at most (nil: no count).
        case write(dollars: Double?, people: Int?)
        case wait(Wait)
    }

    /// What one yes gives: the estimate and a quarter, 25 cents at least, and never less than the estimate with the
    /// `headroom` of the test before a request (`Estimate.headroom`): a yes whose cap stops its own first person
    /// would be a button that does nothing.
    public static func yesGives(estimate: Double, headroom: Double = 0) -> Double {
        // To the next cent, from hundredths of a cent, so the noise of a sum never adds a cent.
        let most = (max(estimate * 1.25, estimate + headroom) * 10_000).rounded() / 100
        return max(0.25, most.rounded(.up) / 100)
    }

    /// What to do about the first round. It never starts by itself: also a free model waits for the yes, since
    /// the read changes what the person's page shows.
    public static func decide(ledger: PersonReadLedger, estimate: Estimate, now: Date) -> Decision {
        if ledger.firstRoundDone { return .write(dollars: nil, people: nil) }
        guard estimate.people > 0 else {
            // People whose request failed still have no read: the round is not done, and the row says so.
            return estimate.retrying > 0 && ledger.approval != nil ? .wait(.retry(people: estimate.retrying)) : .done
        }
        let yes = ledger.approval.flatMap { $0.model == estimate.model && now.timeIntervalSince($0.date) < approvalDays * 86_400 ? $0 : nil }
        guard let yes else {
            if estimate.free { return .wait(.free(people: estimate.people, model: estimate.model)) }
            if !estimate.priceKnown { return .wait(.unknownPrice(people: estimate.people, model: estimate.model)) }
            return .wait(.needsYes(people: estimate.people, dollars: estimate.dollars, model: estimate.model))
        }
        if estimate.free { return .write(dollars: nil, people: nil) }
        if let people = yes.people {
            return people > 0 ? .write(dollars: nil, people: people) : .wait(.unknownPrice(people: estimate.people, model: estimate.model))
        }
        let cap = yes.cap ?? 0
        let left = ((cap - ledger.spent) * 10_000).rounded(.down) / 10_000
        guard left > 0 else { return .wait(.capReached(people: estimate.people, spent: ledger.spent, cap: cap)) }
        return .write(dollars: left, people: nil)
    }

    /// The owner's yes, as the ledger keeps it.
    public static func approved(_ ledger: PersonReadLedger, estimate: Estimate, now: Date) -> PersonReadLedger {
        var out = ledger
        out.approval = estimate.priceKnown || estimate.free
            ? PersonReadLedger.Approval(date: now, model: estimate.model, cap: out.spent + yesGives(estimate: estimate.dollars, headroom: estimate.headroom), people: nil)
            : PersonReadLedger.Approval(date: now, model: estimate.model, cap: nil, people: estimate.people)
        return out
    }

    // MARK: How far the first round is

    /// The people of the first round who were tried, of all its people. For the page and Settings while it runs.
    public struct Progress: Equatable, Sendable {
        public var done: Int
        public var of: Int

        public init(done: Int, of: Int) {
            self.done = done
            self.of = of
        }

        public var text: String { "The coach is writing the reads: \(done) of \(of) \(of == 1 ? "person" : "people") done." }
    }

    /// Nil before the owner's yes and after the round. `candidates`: the people due now. `retrying`: the people
    /// whose request failed and who wait for their next try (`retrying(context:)`): they are not done.
    public static func progress(candidates: [Candidate], ledger: PersonReadLedger, retrying: Int = 0) -> Progress? {
        guard !ledger.firstRoundDone, ledger.approval != nil else { return nil }
        let waiting = Set(candidates.filter { $0.due == .first }.map(\.person))
        let all = waiting.union(ledger.people.keys)
        guard !all.isEmpty else { return nil }
        return Progress(done: max(0, all.count - waiting.count - retrying), of: all.count)
    }

    // MARK: The cap of the rewrites

    /// What the reads outside the first round may still spend. They have no yes of their own.
    public enum Room: Equatable, Sendable {
        case unlimited
        case dollars(Double)
        case people(Int)

        /// Whether one more read of this estimated cost fits.
        func holds(_ cost: Double) -> Bool {
            switch self {
            case .unlimited: true
            case .dollars(let left): cost <= left
            case .people(let left): left > 0
            }
        }
    }

    /// The dollars that the rewrites of a profile may spend in any `rewriteDays`, at least: the cap of the first
    /// round's yes counts when it is larger.
    public static let rewriteFloor = 2.0
    public static let rewriteDays = 30.0

    /// The room of the reads outside the first round, in any 30 days: the larger of `rewriteFloor` and the cap of
    /// the first round's yes; with an unknown price, as many people as the first round had (one run of people at
    /// least); a model on this Mac has no limit.
    public static func rewriteRoom(ledger: PersonReadLedger, priceKnown: Bool, free: Bool, now: Date) -> Room {
        if free { return .unlimited }
        let recent = ledger.rewrites.filter { now.timeIntervalSince($0.date) < rewriteDays * 86_400 }
        guard priceKnown else { return .people(max(0, max(perRun, ledger.firstPeople) - recent.count)) }
        let cap = max(rewriteFloor, ledger.approval?.cap ?? 0)
        let left = cap - recent.reduce(0) { $0 + $1.dollars }
        return .dollars(max(0, (left * 10_000).rounded() / 10_000))
    }

    // MARK: From the profile's files

    /// The estimate of the first round and what the run would do now, for the row in Settings > Coach. It reads the
    /// profile and sends nothing.
    public static func state(paths: Paths, owner: String, model: String, service: UsageEvent.Service, facts: [MeetingFacts]? = nil,
                             now: Date = Date()) -> (estimate: Estimate, decision: Decision, progress: Progress?) {
        let context = PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: facts ?? [])
        let profile = CoachProfile.peek(in: paths.coach)
        let ledger = PersonReadLedger.load(from: paths.coach)
        let candidates = due(context: context, profile: profile, ledger: ledger, now: now)
        var estimate = estimate(candidates: candidates, context: context, profile: profile, model: model, service: service, now: now)
        estimate.retrying = retrying(context: context, profile: profile, ledger: ledger, now: now)
        return (estimate, decide(ledger: ledger, estimate: estimate, now: now), progress(candidates: candidates, ledger: ledger, retrying: estimate.retrying))
    }

    /// A yes for the estimate of now, whatever a row showed. The app's yes is `PeopleSteps.approveReads`, which
    /// checks it against the row.
    public static func approve(paths: Paths, owner: String, model: String, service: UsageEvent.Service, now: Date = Date()) {
        let estimate = state(paths: paths, owner: owner, model: model, service: service, now: now).estimate
        approved(PersonReadLedger.load(from: paths.coach), estimate: estimate, now: now).save(to: paths.coach)
    }
}
