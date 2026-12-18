import Foundation

/// The steps about people that follow the coach's run, in their one order and one after the other: the persona
/// step (its archetypes get what the person's read knows), the small talk step, and the reads. The window app and
/// a worker both run them here, each by `Duty`, so the order and the gates are the same in both.
///
/// The order is also what keeps two spends apart: the small talk step logs its requests with the persona step's
/// purpose and reads its own spend from the log by time, so the two must never run at once. Each step asks
/// `isLive` itself before each request; a call that records ends the run before the next step.
public enum PeopleSteps {
    public typealias Model = (llm: any LanguageModel, name: String, service: UsageEvent.Service)

    public struct Setup: Sendable {
        public var paths: Paths
        public var owner: String
        /// What this process does (`RunMode.runs`).
        public var runs: @Sendable (Duty) -> Bool
        /// The coach and "Keep a read on each person" are both on. Off: no step runs.
        public var on: Bool
        /// The persona step's model, which the small talk step uses too. Nil: no key, or no model chosen.
        public var persona: Model?
        /// The coach's model, for the reads.
        public var coach: Model?
        public var usage: UsageLog
        /// The in-app persona step reads calls from this time on as new calls.
        public var personaSince: Date
        /// The records have their people's ids. Before that, nothing runs: a call would be read as "nobody to read".
        public var referencesReady: Bool
        public var callsPerRound = 10
        /// The switch "Remember small talk", asked at each request.
        public var smallTalkOn: @Sendable () async -> Bool
        public var isLive: @Sendable () async -> Bool
        /// The rows of history for the reads, made only when the reads run. Nil reads every meeting once.
        public var facts: (@Sendable () -> [MeetingFacts])?
        /// How a read is saved through the one writer of the coach's memory. Nil saves to the folder.
        public var saveRead: (@Sendable (_ name: String, _ brief: PersonBrief) async throws -> Void)?
        public var now: @Sendable () -> Date = Date.init

        public init(paths: Paths, owner: String, runs: @escaping @Sendable (Duty) -> Bool, on: Bool, persona: Model?, coach: Model?, usage: UsageLog, personaSince: Date,
                    referencesReady: Bool, smallTalkOn: @escaping @Sendable () async -> Bool, isLive: @escaping @Sendable () async -> Bool,
                    facts: (@Sendable () -> [MeetingFacts])? = nil,
                    saveRead: (@Sendable (_ name: String, _ brief: PersonBrief) async throws -> Void)? = nil) {
            self.paths = paths
            self.owner = owner
            self.runs = runs
            self.on = on
            self.persona = persona
            self.coach = coach
            self.usage = usage
            self.personaSince = personaSince
            self.referencesReady = referencesReady
            self.smallTalkOn = smallTalkOn
            self.isLive = isLive
            self.facts = facts
            self.saveRead = saveRead
        }

        /// The two models from the settings of Settings > AI: Sonnet for the small steps on Anthropic, the coach's
        /// own model for the reads.
        public static func models(provider: AIProvider, chosen: String, key: String?, usage: UsageLog, serverURL: URL) -> (persona: Model?, coach: Model?) {
            (PersonaExtractor.model(provider: provider, chosen: chosen, key: key, usage: usage, serverURL: serverURL),
             PersonReadWriter.model(provider: provider, chosen: chosen, key: key, usage: usage, serverURL: serverURL))
        }
    }

    public struct Outcome: Sendable, Equatable {
        /// Nil for a step that did not run.
        public var persona: PersonaBacklog.Outcome?
        public var smallTalk: SmallTalkRunner.Report?
        public var reads: PersonReadRun.Outcome?
        /// The steps that ran, in their order.
        public var ran: [Duty] = []
        /// One line for the log for each step that did something: counts and a stop reason, never a name, a
        /// title, or a quote. The small talk step writes its own line.
        public var lines: [String] = []

        /// Something on a page may have changed.
        public var changed: Bool {
            let p = persona.map { $0.newCalls.calls + $0.olderCalls.calls + $0.newCalls.people + $0.newCalls.archetypes } ?? 0
            return p + (smallTalk?.calls ?? 0) + (reads?.written ?? 0) > 0
        }
    }

    public static func run(_ s: Setup) async -> Outcome {
        var out = Outcome()
        guard s.on, s.referencesReady, !(await s.isLive()) else { return out }
        let paths = s.paths, usage = s.usage

        if s.runs(.personas), let model = s.persona {
            out.ran.append(.personas)
            let read = archetypeRead(paths: paths)
            let done = await PersonaBacklog.run(
                runner: PersonaRunner(paths: paths, llm: model.llm, owner: s.owner), paths: paths, owner: s.owner, model: model.name, service: model.service,
                since: s.personaSince, referencesReady: s.referencesReady, callsPerRound: s.callsPerRound, now: s.now,
                spent: { from in usage.all().filter { $0.purpose == .persona && $0.date >= from }.reduce(0) { $0 + Pricing.cost($1) } },
                isLive: s.isLive, archetypeRead: read)
            out.persona = done
            if let line = line(done) { out.lines.append(line) }
        }

        if s.runs(.smallTalk), let model = s.persona, !(await s.isLive()) {
            out.ran.append(.smallTalk)
            let runner = SmallTalkRunner(paths: paths, llm: model.llm, owner: s.owner, price: PersonaFill.price(service: model.service, model: model.name),
                                         logged: SmallTalkRunner.logged(usage), now: s.now)
            out.smallTalk = await runner.run(enabled: s.smallTalkOn, isLive: s.isLive)
        }

        if s.runs(.reads), let model = s.coach, !(await s.isLive()) {
            out.ran.append(.reads)
            // The reads have no call: a review of a call that runs beside them is not their spend.
            let done = await PersonReadRun.run(
                llm: model.llm, paths: paths, owner: s.owner, model: model.name, service: model.service, facts: s.facts?(), now: s.now,
                spent: { from in usage.all().filter { $0.purpose == .coach && $0.callID == nil && $0.date >= from }.reduce(0) { $0 + Pricing.cost($1) } },
                isLive: s.isLive, save: s.saveRead)
            out.reads = done
            if let line = line(done) { out.lines.append(line) }
        }
        return out
    }

    /// What the read knows of each person, for the archetype's request: read once for a run, by person id.
    static func archetypeRead(paths: Paths) -> @Sendable (String) -> [String] {
        let profile = CoachProfile.peek(in: paths.coach), saved = CoachPeople.read(paths: paths)
        return { profile.archetypeRead(of: $0, saved: saved) }
    }

    static func line(_ out: PersonaBacklog.Outcome) -> String? {
        let n = out.newCalls, o = out.olderCalls
        guard n.calls + o.calls + n.requests + o.requests + n.people + n.archetypes > 0 else { return nil }
        let stopped = o.stopped ?? n.stopped
        return "Persona step: \(n.calls) new calls, \(o.calls) older calls, \(n.requests + o.requests) requests, sentences for \(n.people) people, "
            + "\(n.archetypes) archetypes" + (stopped.map { ", stopped: \($0)" } ?? "")
    }

    static func line(_ out: PersonReadRun.Outcome) -> String? {
        // A round that waits (the yes, the cap) says so in Settings, not in each run's log.
        guard out.tried > 0 else { return nil }
        return "Person reads: \(out.tried) people tried, \(out.written) written, \(out.requests) requests" + (out.stopped.map { ", stopped: \($0)" } ?? "")
    }
}

extension CoachProfile {
    /// What the archetype's request gets of a person's read: the headline and the points of "How <first name>
    /// thinks", only from a read in the style of now. Empty for anybody else, and for a person who keeps no read.
    public func archetypeRead(of id: String, saved: CoachPeople) -> [String] {
        let id = saved.canonical(id)
        guard !saved.notProfiled.contains(id), let name = saved.name(of: id), let brief = note(on: name, people: saved)?.value.brief,
              brief.shows(ofOwner: false), (brief.style ?? 1) >= PersonBrief.currentStyle else { return [] }
        let thinks = brief.sections.first { PersonReadSection.isThinks(title: $0.title) }?.points.map(\.text) ?? []
        return ([brief.headline] + thinks).compactMap(\.nonBlank)
    }
}

extension PersonReadSection {
    /// The title of the first section, whatever the first name in it: "How Sam thinks".
    public static func isThinks(title: String) -> Bool { title.hasPrefix("How ") && title.hasSuffix(" thinks") }
}

extension PersonReadBacklog.Wait {
    private var people: Int {
        switch self {
        case .needsYes(let n, _, _), .free(let n, _), .unknownPrice(let n, _), .capReached(let n, _, _): n
        }
    }

    /// The row of Settings > Coach for the first round of the reads, in the shape of the first fill's row.
    public var title: String { people == 1 ? "Read for 1 person" : "Reads for \(people) people" }

    public var detail: String {
        switch self {
        case .needsYes(_, let dollars, let model): String(format: "About $%.2f with %@, once.", dollars, model)
        case .free(_, let model): "No cost with \(model)."
        case .unknownPrice(_, let model): "The price of \(model) is not known."
        case .capReached(_, let spent, let cap): String(format: "$%.2f of the $%.2f you agreed to is spent.", spent, cap)
        }
    }

    /// The button of the owner's yes. Nil: no yes is offered, as for a price that is not known.
    public func button(yesGives: Double?) -> String? {
        let write = people == 1 ? "Write it" : "Write them"
        switch self {
        case .free: return write
        case .unknownPrice: return nil
        case .needsYes: return yesGives.map { String(format: "%@, up to $%.2f", write, $0) }
        case .capReached: return yesGives.map { String(format: "%@, up to $%.2f more", write, $0) }
        }
    }
}
