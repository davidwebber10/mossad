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

    /// The steps, in their order.
    public static let duties: [Duty] = [.personas, .smallTalk, .reads]

    public struct Setup: Sendable {
        public var paths: Paths
        public var owner: String
        /// What this process does (`RunMode.runs`).
        public var runs: @Sendable (Duty) -> Bool
        /// The coach and "Keep a read on each person" are both on, asked before each request: off starts no step and
        /// stops a run in work.
        public var on: @Sendable () async -> Bool
        /// The persona step's model, which the small talk step uses too (`ModelJob.SmallStep.habits`). Nil: no key,
        /// or no model chosen.
        public var persona: Model?
        /// The People model (`ModelJob.people`): the reads, and the archetypes of the persona step.
        public var read: Model?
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
        /// How far the first round of the reads is, at its start and after each person: for the row of Settings.
        public var readProgress: (@Sendable (PersonReadBacklog.Progress) async -> Void)?
        public var now: @Sendable () -> Date = Date.init

        public init(paths: Paths, owner: String, runs: @escaping @Sendable (Duty) -> Bool, on: @escaping @Sendable () async -> Bool, persona: Model?, read: Model?, usage: UsageLog, personaSince: Date,
                    referencesReady: Bool, smallTalkOn: @escaping @Sendable () async -> Bool, isLive: @escaping @Sendable () async -> Bool,
                    facts: (@Sendable () -> [MeetingFacts])? = nil,
                    saveRead: (@Sendable (_ name: String, _ brief: PersonBrief) async throws -> Void)? = nil) {
            self.paths = paths
            self.owner = owner
            self.runs = runs
            self.on = on
            self.persona = persona
            self.read = read
            self.usage = usage
            self.personaSince = personaSince
            self.referencesReady = referencesReady
            self.smallTalkOn = smallTalkOn
            self.isLive = isLive
            self.facts = facts
            self.saveRead = saveRead
        }
    }

    /// The switches of the steps, as the settings have them now.
    public struct Switches: Sendable, Equatable {
        /// The coach and "Keep a read on each person".
        public var on: Bool
        /// "Remember small talk".
        public var smallTalk: Bool

        public init(on: Bool, smallTalk: Bool) {
            self.on = on
            self.smallTalk = smallTalk
        }

        public init(_ s: ServiceSettings) { self.init(on: s.coachEnabled && s.personaEnabled, smallTalk: s.rememberSmallTalk) }

        /// From the settings themselves, for a process that reads them again at each ask.
        public static func read(_ d: UserDefaults) -> Switches {
            func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
            return Switches(on: bool("coachEnabled", false) && bool("personaEnabled", true), smallTalk: bool(ServiceSettings.rememberSmallTalkKey, true))
        }
    }

    public struct Outcome: Sendable, Equatable {
        /// Nil for a step that did not run.
        public var persona: PersonaBacklog.Outcome?
        public var smallTalk: SmallTalkRunner.Report?
        public var reads: PersonReadRun.Outcome?
        /// The portraits, which follow the reads under the reads' duty.
        public var portraits: PersonPortraitRun.Outcome?
        /// The steps that ran, in their order.
        public var ran: [Duty] = []
        /// One line for the log for each step that did something: counts and a stop reason, never a name, a
        /// title, or a quote. The small talk step writes its own line.
        public var lines: [String] = []

        /// Something on a page may have changed.
        public var changed: Bool {
            let p = persona.map { $0.newCalls.calls + $0.olderCalls.calls + $0.newCalls.people + $0.newCalls.archetypes } ?? 0
            return p + (smallTalk?.calls ?? 0) + (reads?.written ?? 0) > 0 || portraits?.changed == true
        }
    }

    public static func run(_ s: Setup) async -> Outcome {
        var out = Outcome()
        // Each step asks this before each request: a call that records, or a switch that went off.
        let on = s.on, isLive = s.isLive
        let stop: @Sendable () async -> Bool = {
            if await isLive() { return true }
            return !(await on())
        }
        guard s.referencesReady, !(await stop()) else { return out }
        let paths = s.paths, usage = s.usage

        if s.runs(.personas), let model = s.persona {
            out.ran.append(.personas)
            let read = archetypeRead(paths: paths)
            // The archetype is the People model's, as the read is; with none, the step's own model names it.
            let archetype = s.read.map { (llm: $0.llm, price: PersonaFill.price(service: $0.service, model: $0.name).cost) }
            let done = await PersonaBacklog.run(
                runner: PersonaRunner(paths: paths, llm: model.llm, owner: s.owner, archetype: archetype), paths: paths, owner: s.owner, model: model.name,
                service: model.service, since: s.personaSince, referencesReady: s.referencesReady, archetypePrice: archetype?.price,
                callsPerRound: s.callsPerRound, now: s.now,
                spent: { from in usage.all().filter { $0.purpose == .persona && $0.date >= from }.reduce(0) { $0 + Pricing.cost($1) } },
                isLive: stop, archetypeRead: read)
            out.persona = done
            if let line = line(done, off: !(await on())) { out.lines.append(line) }
        }

        if s.runs(.smallTalk), let model = s.persona, !(await stop()) {
            out.ran.append(.smallTalk)
            let runner = SmallTalkRunner(paths: paths, llm: model.llm, owner: s.owner, price: PersonaFill.price(service: model.service, model: model.name),
                                         logged: SmallTalkRunner.logged(usage), now: s.now)
            out.smallTalk = await runner.run(enabled: s.smallTalkOn, isLive: stop)
            // A request that was on its way when "Keep a read" went off for a person can still save a line of them.
            let saved = CoachPeople.read(paths: paths), store = SmallTalkStore(paths: paths)
            for id in saved.notProfiled { (saved.ids(of: id) + [id]).forEach(store.delete(person:)) }
            // A person who was deleted leaves no small talk behind. Only with the people known: a file that does not
            // read says nothing about who is gone.
            let orphans = store.removeOrphans(people: PeopleStore.peek(in: paths.people))
            if orphans > 0 { out.lines.append("Small talk: \(orphans) \(orphans == 1 ? "file" : "files") of people who are gone removed") }
        }

        if s.runs(.reads), let model = s.read, !(await stop()) {
            out.ran.append(.reads)
            // The reads have no call: a review of a call that runs beside them is not their spend.
            let done = await PersonReadRun.run(
                llm: model.llm, paths: paths, owner: s.owner, model: model.name, service: model.service, facts: s.facts?(), now: s.now,
                spent: { from in usage.all().filter { $0.purpose == .coach && $0.callID == nil && $0.date >= from }.reduce(0) { $0 + Pricing.cost($1) } },
                isLive: stop, progress: s.readProgress, save: s.saveRead)
            out.reads = done
            if let line = line(done, off: !(await on())) { out.lines.append(line) }
        }

        // The portraits, right after the reads and by their gates: a read that this run wrote gets its card now.
        if s.runs(.reads), let model = s.read, !(await stop()) {
            var done = await PersonPortraitRun.run(
                llm: model.llm, paths: paths, owner: s.owner, model: model.name, service: model.service, now: s.now,
                spent: { from in usage.all().filter { $0.purpose == .coach && $0.callID == nil && $0.date >= from }.reduce(0) { $0 + Pricing.cost($1) } },
                isLive: stop)
            if done.stopped == "a call", !(await on()) { done.stopped = "the switch went off" }
            out.portraits = done
            if let line = done.line { out.lines.append(line) }
        }
        return out
    }

    /// The owner's yes to the first round of the reads. It is saved only when the estimate of now, made with the same
    /// rows of history as the run's, asks for no more than the row showed (`YesOffer.approves`): the same model, no
    /// more people, no more dollars. Else nothing is saved, and the answer is the row of now.
    @discardableResult
    public static func approveReads(shown: YesOffer, paths: Paths, owner: String, model: String, service: UsageEvent.Service, facts: [MeetingFacts]?,
                                    now: Date = Date()) -> (saved: Bool, decision: PersonReadBacklog.Decision, offer: YesOffer) {
        let state = PersonReadBacklog.state(paths: paths, owner: owner, model: model, service: service, facts: facts, now: now)
        guard shown.approves(state.estimate.offer) else { return (false, state.decision, state.estimate.offer) }
        let ledger = PersonReadBacklog.approved(PersonReadLedger.load(from: paths.coach), estimate: state.estimate, now: now)
        ledger.save(to: paths.coach)
        return (true, PersonReadBacklog.decide(ledger: ledger, estimate: state.estimate, now: now), state.estimate.offer)
    }

    /// What the read knows of each person, for the archetype's request: read once for a run, by person id.
    static func archetypeRead(paths: Paths) -> @Sendable (String) -> [String] {
        let profile = CoachProfile.peek(in: paths.coach), saved = CoachPeople.read(paths: paths)
        return { profile.archetypeRead(of: $0, saved: saved) }
    }

    /// A runner knows one reason to stop before a request, "a call": with the switch off, the line says so.
    private static func reason(_ stopped: String?, off: Bool) -> String {
        stopped.map { ", stopped: \(off && $0 == "a call" ? "the switch went off" : $0)" } ?? ""
    }

    static func line(_ out: PersonaBacklog.Outcome, off: Bool = false) -> String? {
        let n = out.newCalls, o = out.olderCalls
        guard n.calls + o.calls + n.requests + o.requests + n.people + n.archetypes > 0 else { return nil }
        return "Persona step: \(n.calls) new calls, \(o.calls) older calls, \(n.requests + o.requests) requests, sentences for \(n.people) people, "
            + "\(n.archetypes) archetypes" + reason(o.stopped ?? n.stopped, off: off)
    }

    static func line(_ out: PersonReadRun.Outcome, off: Bool = false) -> String? {
        // A round that waits (the yes, the cap) says so in Settings, not in each run's log.
        guard out.tried > 0 else { return nil }
        return "Person reads: \(out.tried) people tried, \(out.written) written, \(out.failed) failed, \(out.requests) requests"
            + (out.cancelled > 0 ? ", \(out.cancelled) cancelled" : "") + (out.busy > 0 ? ", \(out.busy) not taken by the provider" : "")
            + reason(out.stopped, off: off)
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
        case .needsYes(let n, _, _), .free(let n, _), .unknownPrice(let n, _), .capReached(let n, _, _), .retry(let n): n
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
        case .retry: "A request failed. The coach tries again within a day."
        }
    }

    /// The button of the owner's yes. A price that is not known names no dollars: the yes is for the row's count
    /// of people. Nil: no yes is offered, as for people whose request failed, who are tried again without one.
    public func button(yesGives: Double?) -> String? {
        let write = people == 1 ? "Write it" : "Write them"
        switch self {
        case .free, .unknownPrice: return write
        case .retry: return nil
        case .needsYes: return yesGives.map { String(format: "%@, up to $%.2f", write, $0) }
        case .capReached: return yesGives.map { String(format: "%@, up to $%.2f more", write, $0) }
        }
    }
}

extension PersonReadBacklog.Progress {
    /// The same row while the first round runs, after the yes: the title stays and the detail says how far it is.
    public var title: String { of == 1 ? "Read for 1 person" : "Reads for \(of) people" }

    public var detail: String { of == 1 ? "The coach is writing it." : "The coach is writing them: \(done) of \(of) done." }
}
