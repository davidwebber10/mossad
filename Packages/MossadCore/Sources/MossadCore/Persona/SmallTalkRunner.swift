import Foundation

/// Runs the small talk step over the calls that are due: one small request for each call. A crash before a save
/// loses nothing: the call is due again. It never runs while a call is recorded or with the switch off: both are
/// asked before each request. A person the owner keeps no read on is no person of a request.
public actor SmallTalkRunner {
    public struct Report: Sendable, Equatable {
        /// The calls this run took up: read, or left out for good.
        public var calls: Int
        public var requests: Int
        /// The facts that passed the checks and were saved.
        public var facts: Int
        /// The calls that were due when the run started, before its limits.
        public var due: Int
        /// Why it stopped early, when it did.
        public var stopped: String?

        public init(calls: Int = 0, requests: Int = 0, facts: Int = 0, due: Int = 0, stopped: String? = nil) {
            self.calls = calls
            self.requests = requests
            self.facts = facts
            self.due = due
            self.stopped = stopped
        }
    }

    /// `new`: a call from the step's first run on, read within a week of its end, with no question. `older`: a call
    /// from the 90 days before the first run; the first run reads them all, newest first, until `olderCap`, and a
    /// run that a call or the switch stopped goes on at the next run. `late`: a call from the first run on that
    /// became due long after it ended (the switch was off, the call changed, a new prompt).
    public enum Group: Sendable, Equatable { case new, older, late }

    /// The most the older calls may cost, all together, for good.
    public static let olderCap = 1.0
    /// The most the late calls may cost in 30 days.
    public static let lateCap = 1.0
    static let windowDays = 30.0
    /// How far before the step's first run a call is still read.
    public static let olderDays = 90.0
    static let newDays = 7.0
    /// The calls of one run: this many new ones, and this many late ones. The older calls are all read in one run.
    public static let callsPerRun = 10
    /// Tokens of one reply, for the estimate.
    static let estimateOutputTokens = 300

    public typealias Price = (known: Bool, cost: @Sendable (Int, Int) -> Double)

    private let paths: Paths
    private let llm: any LanguageModel
    private let extractor: SmallTalkExtractor
    private let owner: String
    private let price: Price
    private let logged: (@Sendable (String, Date) -> Double?)?
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    /// `price`: the dollars of a request's tokens, and whether the price is known (`PersonaFill.price`). `logged`:
    /// what the usage log holds for a call's requests from a time on (`SmallTalkRunner.logged`), nil when there is
    /// no log: the step then counts its spend from the sizes of the request and the reply.
    public init(paths: Paths, llm: any LanguageModel, owner: String, price: Price, logged: (@Sendable (String, Date) -> Double?)? = nil,
                calendar: Calendar = .current, now: @escaping @Sendable () -> Date = Date.init) {
        self.paths = paths
        self.llm = llm
        extractor = SmallTalkExtractor(llm: llm)
        self.owner = owner
        self.price = price
        self.logged = logged
        self.calendar = calendar
        self.now = now
    }

    /// What the usage log holds for the small talk requests of a call from `from` on. The requests are logged with
    /// the persona step's purpose, so the two steps must not run at the same time.
    public static func logged(_ usage: UsageLog) -> @Sendable (String, Date) -> Double? {
        { callID, from in
            let events = usage.events(forCall: callID).events.filter { $0.purpose == .persona && $0.date >= from }
            return events.isEmpty ? nil : events.reduce(0) { $0 + Pricing.cost($1) }
        }
    }

    /// The records as the coach reads them: the owner's lines under the owner's name of now.
    static func records(paths: Paths, owner: String) -> [CallRecord] {
        let identity = OwnerIdentity.read(name: owner, paths: paths)
        return ProcessingQueue(paths: paths).allRecords().map(identity.withCurrentName)
    }

    /// The group of a call, nil for one that is never read: it started more than 90 days before the step's first run.
    static func group(_ r: CallRecord, since: Date, now: Date) -> Group? {
        guard r.start >= since.addingTimeInterval(-olderDays * 86_400) else { return nil }
        if r.start < since { return .older }
        return now.timeIntervalSince(r.end) <= newDays * 86_400 ? .new : .late
    }

    /// The calls to read, newest first: written, of this profile, heard by Mossad, with lines, and not read with
    /// this prompt as they are now.
    static func due(_ records: [CallRecord], ledger: SmallTalkLedger, since: Date, saved: CoachPeople, owner: String, now: Date) -> [(record: CallRecord, group: Group)] {
        records.filter { r in
            r.status == .written && r.moveTo == nil && !r.isNotesOnly && !r.utterances.isEmpty && !ledger.isRead(r, saved: saved, owner: owner)
        }
        .sorted { ($0.start, $0.id) > ($1.start, $1.id) }
        .compactMap { r in group(r, since: since, now: now).map { (r, $0) } }
    }

    /// What reading the older calls would send, with no request and nothing started: the calls, the requests, and
    /// the dollars. The dollars are nil when the model's price is not known. The step itself stops at `olderCap`.
    public static func estimate(paths: Paths, owner: String, now: Date = Date(), price: Price, calendar: Calendar = .current)
        -> (calls: Int, requests: Int, dollars: Double?) {
        let records = Self.records(paths: paths, owner: owner)
        let saved = CoachPeople.read(paths: paths)
        let ledger = SmallTalkLedger.load(from: SmallTalkStore(paths: paths).directory)
        let older = due(records, ledger: ledger, since: ledger.since ?? now, saved: saved, owner: owner, now: now).filter { $0.group == .older }
        var requests = 0, dollars = 0.0
        for (r, _) in older {
            let speakers = PersonaExtractor.speakers(in: r, saved: saved, owner: owner, excluded: saved.notProfiled)
            guard let req = SmallTalkExtractor.request(for: r, speakers: speakers, owner: owner, calendar: calendar) else { continue }
            requests += 1
            dollars += price.cost((req.system.count + req.user.count) / 4, estimateOutputTokens)
        }
        return (older.count, requests, price.known ? dollars : nil)
    }

    /// One run. `enabled` is the owner's switch "Remember small talk"; `isLive` says whether a call records. Both
    /// are asked at the start and before each request.
    public func run(enabled: @Sendable () async -> Bool, isLive: @Sendable () async -> Bool) async -> Report {
        var report = Report()
        guard await enabled() else { report.stopped = "off"; return report }
        if await isLive() { report.stopped = "a call is being recorded"; return report }
        let store = SmallTalkStore(paths: paths)
        var ledger = SmallTalkLedger.load(from: store.directory)
        let since = ledger.since ?? now()
        if ledger.since == nil {
            ledger.since = since
            ledger.save(to: store.directory)
        }
        let records = Self.records(paths: paths, owner: owner)
        let due = Self.due(records, ledger: ledger, since: since, saved: CoachPeople.read(paths: paths), owner: owner, now: now())
        report.due = due.count
        var closed: [Group: String] = [:]
        var proposed = 0
        // The older calls have no pace: one run reads them all, newest first, up to their cap. A fill spread over
        // many runs would take hours.
        let paced = due.filter({ $0.group == .new }).prefix(Self.callsPerRun) + due.filter({ $0.group == .late }).prefix(Self.callsPerRun)
        for (r, group) in paced + due.filter({ $0.group == .older }) {
            if closed[group] != nil { continue }
            guard await enabled() else { report.stopped = "off"; break }
            if await isLive() { report.stopped = "a call is being recorded"; break }
            guard isHere(r.id) else { continue }
            // The people may change during a long run: read them for each call.
            let saved = CoachPeople.read(paths: paths)
            let speakers = PersonaExtractor.speakers(in: r, saved: saved, owner: owner, excluded: saved.notProfiled)
            var input = 0
            if let req = SmallTalkExtractor.request(for: r, speakers: speakers, owner: owner, calendar: calendar) {
                input = (req.system.count + req.user.count) / 4
                if group != .new {
                    guard price.known else { closed[group] = "the price is not known"; continue }
                    let spent = group == .older ? ledger.olderSpent : ledger.lateSpent(now: now())
                    guard spent + price.cost(input, SmallTalkExtractor.worstOutputTokens) <= (group == .older ? Self.olderCap : Self.lateCap) else {
                        closed[group] = "the cap"
                        continue
                    }
                }
                // A small on-device model cannot hold the lines: the step waits for a provider that can.
                if let small = llm as? any ContextLimitedModel,
                   await small.tokenCount(req.system + req.user) + Self.estimateOutputTokens * 2 > small.contextTokens() {
                    report.stopped = "the model's context is too small"
                    break
                }
            }
            // The usage log has the real clock, whatever clock the step was given, and keeps whole seconds.
            let began = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            do {
                let result = try await extractor.extract(r, speakers: speakers, owner: owner, saved: saved, calendar: calendar)
                if result.sent {
                    report.requests += 1
                    // The spend is saved before the facts: a stop after a paid request still counts it.
                    charge(max(logged?(r.id, began) ?? 0, price.cost(result.inputTokens, result.outputTokens)), group, &ledger)
                    ledger.save(to: store.directory)
                }
                // The owner deleted the meeting or marked it for another profile while the request was out: its
                // removal may have run already, so nothing of it is saved now.
                guard isHere(r.id) else { continue }
                // The call's facts, read again, replace its facts of before for every person: a voice named as
                // someone else takes its facts from the first person.
                let left = try store.replace(callID: r.id, with: result.facts)
                ledger.markRead(r, saved: saved, owner: owner)
                ledger.save(to: store.directory)
                report.calls += 1
                report.facts += result.facts.filter { !left.contains($0.person) }.count
                proposed += result.proposed
            } catch let e as SummaryError where Self.isReply(e) {
                // The model answered, but not in the shape asked: asking again gives the same, so the call is left out.
                report.requests += 1
                charge(max(logged?(r.id, began) ?? 0, price.cost(input, 0)), group, &ledger)
                leaveOut(r, store: store, ledger: &ledger, saved: saved)
                report.calls += 1
                Log.error("The small talk step left out \(r.id): \(Self.kind(e))")
            } catch {
                if let cost = logged?(r.id, began), cost > 0 { charge(cost, group, &ledger) }
                // A failure that repeats on one call: after a few, the call is left out and the later calls go on.
                ledger.failures[r.id, default: 0] += 1
                if ledger.failures[r.id, default: 0] >= SmallTalkLedger.maxFailures {
                    leaveOut(r, store: store, ledger: &ledger, saved: saved)
                    report.calls += 1
                    Log.error("The small talk step left out \(r.id) after \(SmallTalkLedger.maxFailures) failures: \(Self.kind(error))")
                    continue
                }
                ledger.save(to: store.directory)
                Log.error("The small talk step for \(r.id) waits: \(Self.kind(error))")
                report.stopped = "an error"
                break
            }
        }
        if report.stopped == nil { report.stopped = closed[.older] ?? closed[.late] }
        // Counts only, never words.
        if report.calls > 0 || report.requests > 0 {
            Log.info("Small talk step: \(report.calls) calls read with \(report.requests) requests, \(report.facts) of \(proposed) facts kept" +
                     (report.stopped.map { ", stopped: \($0)" } ?? ""))
        }
        return report
    }

    /// The meeting is still this profile's, as the disk says now: a run can be long.
    private func isHere(_ id: String) -> Bool {
        guard !DeleteLedger.ids(paths).contains(id), let r = try? CallRecord.load(from: paths.callDirectory(id)) else { return false }
        return r.status == .written && r.moveTo == nil
    }

    /// A new call has no cap, so its spend is not kept.
    private func charge(_ dollars: Double, _ group: Group, _ ledger: inout SmallTalkLedger) {
        guard dollars > 0 else { return }
        switch group {
        case .new: break
        case .older: ledger.olderSpent += dollars
        case .late: ledger.lateSpends.append(SmallTalkLedger.Spend(date: now(), dollars: dollars))
        }
        let from = now().addingTimeInterval(-Self.windowDays * 86_400)
        ledger.lateSpends.removeAll { $0.date < from }
    }

    /// A call that is left out for good: read as it is now, with none of its facts of before.
    private func leaveOut(_ r: CallRecord, store: SmallTalkStore, ledger: inout SmallTalkLedger, saved: CoachPeople) {
        _ = try? store.replace(callID: r.id, with: [])
        ledger.markRead(r, saved: saved, owner: owner)
        ledger.save(to: store.directory)
    }

    /// A reply that came back in another shape: asking again gives the same.
    static func isReply(_ e: SummaryError) -> Bool {
        switch e {
        case .malformed, .refused, .cutOff: true
        default: false
        }
    }

    /// The kind of an error for the log: its text can hold a path or the words of a reply.
    static func kind(_ error: Error) -> String {
        if let e = error as? SummaryError {
            switch e {
            case .http(let code, _): return "HTTP \(code)"
            case .refused: return "refused"
            case .malformed: return "a reply in another shape"
            case .cutOff: return "a reply cut off"
            }
        }
        let e = error as NSError
        return "\(e.domain) \(e.code)"
    }
}
