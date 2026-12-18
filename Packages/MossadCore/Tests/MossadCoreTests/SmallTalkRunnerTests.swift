import XCTest
@testable import MossadCore

/// Small talk: which calls the step reads, when it stops, and what it costs at most. No request goes to a provider:
/// the model is a stub.
final class SmallTalkRunnerTests: XCTestCase {
    private let t0 = SmallTalkRulesTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private var store: SmallTalkStore { SmallTalkStore(paths: paths) }
    private var ledger: SmallTalkLedger { SmallTalkLedger.load(from: store.directory) }
    private var sam: Person { SmallTalkCalls.sam }
    private var ana: Person { SmallTalkCalls.ana }
    /// The day the step first runs in most tests: calls before it are older calls.
    private let first = 100.0

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("smalltalk-run-\(UUID().uuidString)")
        try paths.ensureDirectories()
        try people([SmallTalkCalls.avery, sam, ana])
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func people(_ list: [Person]) throws { try PeopleStore(directory: paths.people).replaceAll(list) }

    @discardableResult
    private func save(_ r: CallRecord) throws -> CallRecord {
        try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
        try r.save(to: paths.callDirectory(r.id))
        return r
    }

    @discardableResult
    private func call(_ id: String, day: Double) throws -> CallRecord { try save(SmallTalkCalls.call(id, day: day)) }

    /// Sam's trip, as the model would give it for any of the made-up calls.
    private var trip: [String: Any] {
        let h = SmallTalkCalls.speakers(SmallTalkCalls.call("x")).first { $0.name == "Sam Carter" }!.handle
        return SmallTalkCalls.tripFact(person: h, fact: "\(h) flies to Italy in January for two weeks.")
    }

    private typealias Price = (known: Bool, cost: @Sendable (Int, Int) -> Double)
    private let cheap: Price = (true, { _, _ in 0.001 })

    private func run(_ model: any LanguageModel, day: Double, enabled: Bool = true, live: Bool = false, price: Price? = nil,
                     logged: (@Sendable (String, Date) -> Double?)? = nil) async -> SmallTalkRunner.Report {
        let now = t0.addingTimeInterval(day * 86_400)
        let runner = SmallTalkRunner(paths: paths, llm: model, owner: "Avery Webb", price: price ?? cheap, logged: logged, calendar: SmallTalkCalls.calendar, now: { now })
        return await runner.run(enabled: { enabled }, isLive: { live })
    }

    /// The step's first run, with nothing to read.
    private func start() async {
        let report = await run(SmallTalkStubModel(facts: []), day: first)
        XCTAssertEqual(report, SmallTalkRunner.Report())
        XCTAssertEqual(ledger.since, t0.addingTimeInterval(first * 86_400))
    }

    // MARK: The gates

    func testOffOrDuringACallSendsNothingAndStartsNothing() async throws {
        try call("c1", day: 99)
        let model = SmallTalkStubModel(facts: [trip])
        var report = await run(model, day: first, enabled: false)
        XCTAssertEqual(report.stopped, "off")
        report = await run(model, day: first, live: true)
        XCTAssertEqual(report.stopped, "a call is being recorded")
        XCTAssertTrue(model.users.isEmpty)
        XCTAssertNil(ledger.since, "the step has not started: the 90 days count from the first run that may read")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.path), "off writes no file")
    }

    func testTheSwitchAndTheCallAreAskedBeforeEachRequest() async throws {
        await start()
        for n in 1...3 { try call("c\(n)", day: first + Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let asked = SmallTalkCounter()
        let now = t0.addingTimeInterval((first + 4) * 86_400)
        let runner = SmallTalkRunner(paths: paths, llm: model, owner: "Avery Webb", price: cheap, calendar: SmallTalkCalls.calendar, now: { now })
        // Asked at the start and before each request.
        var report = await runner.run(enabled: { asked.next() <= 2 }, isLive: { false })
        XCTAssertEqual(model.users.count, 1)
        XCTAssertEqual(report.stopped, "off")
        XCTAssertEqual(report.calls, 1)
        let live = SmallTalkCounter()
        report = await runner.run(enabled: { true }, isLive: { live.next() > 2 })
        XCTAssertEqual(model.users.count, 2)
        XCTAssertEqual(report.stopped, "a call is being recorded")
    }

    func testAPersonWithNoReadGivesNoFactAndIsNoPersonOfTheRequest() async throws {
        await start()
        var off = sam
        off.doNotProfile = true
        try people([SmallTalkCalls.avery, off, ana])
        try save(SmallTalkCalls.call("c1", day: first + 1, lines: [("Ana Ruiz", 30, "Morning all, the garden is finally planted.")]))
        // The model gives Sam's trip all the same, for the only handle there is.
        let model = SmallTalkStubModel(facts: [SmallTalkCalls.tripFact(line: 2, person: "P1", fact: "P1 flies to Italy in January.")])
        let report = await run(model, day: first + 2)
        XCTAssertEqual(report.requests, 1)
        XCTAssertEqual(report.facts, 0)
        XCTAssertTrue(try XCTUnwrap(model.users.first).contains("People: P1."), "Ana alone")
        XCTAssertTrue(try XCTUnwrap(model.users.first).contains("| Other | Good, thanks."), "Sam's lines are context")
        XCTAssertTrue(store.people().isEmpty)

        var anaOff = ana
        anaOff.doNotProfile = true
        try people([SmallTalkCalls.avery, off, anaOff])
        try call("c2", day: first + 2)
        let none = SmallTalkStubModel(facts: [trip])
        let second = await run(none, day: first + 3)
        XCTAssertTrue(none.users.isEmpty, "nobody to read: no request")
        XCTAssertEqual(second.calls, 1, "and the call is read: it is not asked at each run")
    }

    // MARK: New calls

    func testANewCallIsReadOnceAndItsFactsAreSaved() async throws {
        await start()
        let r = try call("c1", day: first + 1)
        let model = SmallTalkStubModel(facts: [trip])
        let report = await run(model, day: first + 1.1)
        XCTAssertEqual(report, SmallTalkRunner.Report(calls: 1, requests: 1, facts: 1, due: 1, stopped: nil))
        XCTAssertEqual(model.purposes, [.persona])
        XCTAssertEqual(model.callIDs, ["c1"])
        let facts = store.facts(of: sam.id.rawValue, saved: CoachPeople.read(paths: paths))
        XCTAssertEqual(facts.map(\.text), ["Sam flies to Italy in January for two weeks."])
        XCTAssertEqual(SmallTalkRules.standing(facts, records: ["c1": r], saved: CoachPeople.read(paths: paths)), facts)
        XCTAssertTrue(ledger.isRead(r, saved: CoachPeople.read(paths: paths), owner: "Avery Webb"))
        XCTAssertEqual(ledger.olderSpent, 0, "a new call is not under the cap of the older calls")
        let again = await run(model, day: first + 1.2)
        XCTAssertEqual(again, SmallTalkRunner.Report())
        XCTAssertEqual(model.users.count, 1, "one request for a call")
    }

    func testACallThatChangedIsReadAgainAndItsFactsAreReplaced() async throws {
        await start()
        var r = try call("c1", day: first + 1)
        _ = await run(SmallTalkStubModel(facts: [trip]), day: first + 1.1)
        XCTAssertEqual(store.facts(of: sam.id.rawValue).count, 1)
        // The voice was Lee's all along: the owner names it again.
        try people([SmallTalkCalls.avery, sam, ana, SmallTalkCalls.lee])
        r.speakerNames["them:A"] = "Lee Park"
        try save(r)
        let h = try XCTUnwrap(SmallTalkCalls.speakers(r, [SmallTalkCalls.avery, sam, ana, SmallTalkCalls.lee]).first { $0.name == "Lee Park" }?.handle)
        let model = SmallTalkStubModel(facts: [SmallTalkCalls.tripFact(person: h, fact: "\(h) flies to Italy in January.")])
        let report = await run(model, day: first + 1.2)
        XCTAssertEqual(report.requests, 1)
        XCTAssertTrue(store.facts(of: sam.id.rawValue).isEmpty, "the fact was never Sam's")
        XCTAssertEqual(store.facts(of: SmallTalkCalls.lee.id.rawValue).map(\.text), ["Lee flies to Italy in January."])
    }

    func testTheStampIsThisStepsOwn() throws {
        let r = SmallTalkCalls.call("c1")
        let saved = CoachPeople(people: [SmallTalkCalls.avery, sam, ana])
        let stamp = SmallTalkLedger.stamp(r, saved: saved, owner: "Avery Webb")
        XCTAssertTrue(stamp.hasPrefix("v\(SmallTalkExtractor.promptVersion)|"))
        let persona = PersonaLedger.stamp(r, saved: saved, owner: "Avery Webb")
        XCTAssertEqual(stamp.split(separator: "|").last, persona.split(separator: "|").last, "the persona step's hash of the call")
        XCTAssertEqual(stamp.split(separator: "|").count, 2, "and not its prompt version: a new persona prompt reads no call again here")
        var named = r
        named.speakerNames["them:B"] = "Lee Park"
        XCTAssertNotEqual(SmallTalkLedger.stamp(named, saved: CoachPeople(people: [SmallTalkCalls.avery, sam, ana, SmallTalkCalls.lee]), owner: "Avery Webb"), stamp)
        var l = SmallTalkLedger()
        l.markRead(r, saved: saved, owner: "Avery Webb")
        XCTAssertTrue(l.isRead(r, saved: saved, owner: "Avery Webb"))
        l.markDue(["c1"])
        XCTAssertFalse(l.isRead(r, saved: saved, owner: "Avery Webb"))
        XCTAssertTrue(l.wasRead("c1"))
    }

    // MARK: Which calls

    func testOnlyAWrittenRecordingOfThisProfileWithLinesIsDue() {
        let since = t0.addingTimeInterval(first * 86_400), now = since.addingTimeInterval(86_400)
        let saved = CoachPeople(people: [SmallTalkCalls.avery, sam, ana])
        func due(_ change: (inout CallRecord) -> Void) -> Bool {
            var r = SmallTalkCalls.call("c1", day: first + 0.5)
            change(&r)
            return !SmallTalkRunner.due([r], ledger: SmallTalkLedger(), since: since, saved: saved, owner: "Avery Webb", now: now).isEmpty
        }
        XCTAssertTrue(due { _ in })
        XCTAssertFalse(due { $0.status = .summarized }, "not written yet")
        XCTAssertFalse(due { $0.moveTo = "work" }, "marked for another profile")
        XCTAssertFalse(due { $0.source = CallRecord.geminiNotesSource }, "notes only: Mossad did not hear its people")
        XCTAssertFalse(due { $0.utterances = [] }, "no lines")
    }

    func testTheGroupsAreNewOlderAndLate() {
        let since = t0.addingTimeInterval(first * 86_400)
        func group(start: Double, now: Double) -> SmallTalkRunner.Group? {
            SmallTalkRunner.group(SmallTalkCalls.call("c", day: start), since: since, now: t0.addingTimeInterval(now * 86_400))
        }
        XCTAssertEqual(group(start: first + 1, now: first + 2), .new)
        XCTAssertEqual(group(start: first, now: first + 6.9), .new, "from the step's first run on")
        XCTAssertEqual(group(start: first - 1, now: first), .older)
        XCTAssertEqual(group(start: first - 90, now: first + 300), .older, "the 90 days count from the first run, not from today")
        XCTAssertNil(group(start: first - 90.1, now: first), "older than 90 days is never read")
        XCTAssertEqual(group(start: first + 1, now: first + 9), .late, "a call that became due long after it ended has a cap too")
        XCTAssertEqual(SmallTalkRunner.olderCap, 1.0)
        XCTAssertEqual(SmallTalkRunner.callsPerRun, 10)
    }

    func testOlderCallsAreReadNewestFirstInOneRunAndNeverPast90Days() async throws {
        for n in 1...13 { try call("c\(n)", day: first - Double(n)) }
        try call("old", day: first - 91)
        let model = SmallTalkStubModel(facts: [trip])
        var report = await run(model, day: first)
        XCTAssertEqual(model.callIDs, (1...13).map { "c\($0)" })
        XCTAssertEqual([report.calls, report.requests, report.facts, report.due], [13, 13, 13, 13])
        XCTAssertNil(report.stopped)
        XCTAssertEqual(ledger.olderSpent, 0.013, accuracy: 0.0001)
        report = await run(model, day: first + 0.2)
        XCTAssertEqual(report, SmallTalkRunner.Report())
        XCTAssertEqual(model.users.count, 13, "the call of 91 days before the first run is never read")
        XCTAssertEqual(store.facts(of: sam.id.rawValue).count, 1, "one fact for a subject: the newest")
        XCTAssertEqual(store.facts(of: sam.id.rawValue).first?.callID, "c1")
    }

    // MARK: The fill of the older calls

    func testTheFillReadsSixtyOlderCallsInOneRunAndASecondRunSendsNothing() async throws {
        for n in 1...60 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let report = await run(model, day: first)
        XCTAssertEqual(model.callIDs, (1...60).map { "c\($0)" }, "newest first, one request after the other")
        XCTAssertEqual([report.calls, report.requests, report.due], [60, 60, 60])
        XCTAssertNil(report.stopped)
        XCTAssertEqual(ledger.olderSpent, 0.06, accuracy: 0.0001)
        let again = await run(model, day: first + 0.1)
        XCTAssertEqual(again, SmallTalkRunner.Report())
        XCTAssertEqual(model.users.count, 60)
    }

    func testACallThatStartsDuringTheFillStopsItAndTheNextRunGoesOn() async throws {
        for n in 1...60 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let asked = SmallTalkCounter()
        let now = t0.addingTimeInterval(first * 86_400)
        let runner = SmallTalkRunner(paths: paths, llm: model, owner: "Avery Webb", price: cheap, calendar: SmallTalkCalls.calendar, now: { now })
        // Asked at the start and before each request: a call starts after the seventh.
        var report = await runner.run(enabled: { true }, isLive: { asked.next() > 8 })
        XCTAssertEqual(report.stopped, "a call is being recorded")
        XCTAssertEqual(model.callIDs, (1...7).map { "c\($0)" })
        XCTAssertEqual(report.calls, 7)
        report = await runner.run(enabled: { true }, isLive: { false })
        XCTAssertEqual(model.callIDs.count, 60)
        XCTAssertEqual(model.callIDs[7], "c8", "it goes on where it stopped")
        XCTAssertEqual(Set(model.callIDs).count, 60, "no call is read twice")
        XCTAssertNil(report.stopped)
    }

    func testTheSwitchOffStopsTheFill() async throws {
        for n in 1...20 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let asked = SmallTalkCounter()
        let now = t0.addingTimeInterval(first * 86_400)
        let runner = SmallTalkRunner(paths: paths, llm: model, owner: "Avery Webb", price: cheap, calendar: SmallTalkCalls.calendar, now: { now })
        let report = await runner.run(enabled: { asked.next() <= 4 }, isLive: { false })
        XCTAssertEqual(report.stopped, "off")
        XCTAssertEqual(model.callIDs.count, 3)
    }

    func testTheCapStopsTheFillForGood() async throws {
        for n in 1...60 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let price: Price = (true, { _, _ in 0.03 })
        var report = await run(model, day: first, price: price)
        XCTAssertEqual(report.requests, 33, "a 34th request could pass $1")
        XCTAssertEqual(report.stopped, "the cap")
        XCTAssertEqual(ledger.olderSpent, 0.99, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(ledger.olderSpent, SmallTalkRunner.olderCap)
        report = await run(model, day: first + 45, price: price)
        XCTAssertEqual(report.requests, 0)
        XCTAssertEqual(report.stopped, "the cap")
        XCTAssertEqual(model.users.count, 33)
    }

    func testNewAndLateCallsKeepTheirPace() async throws {
        await start()
        for n in 1...12 { try call("n\(n)", day: first + 20 + Double(n) / 100) }
        for n in 1...12 { try call("l\(n)", day: first + Double(n) / 100) }
        let model = SmallTalkStubModel(facts: [trip])
        let report = await run(model, day: first + 21)
        XCTAssertEqual(model.callIDs.filter { $0.hasPrefix("n") }.count, 10, "ten new calls a run")
        XCTAssertEqual(model.callIDs.filter { $0.hasPrefix("l") }.count, 10, "ten late calls a run")
        XCTAssertEqual(report.due, 24)
    }

    // MARK: The cap

    func testTheCapOfTheOlderCallsHoldsAcrossRunsAndNewCallsGoOn() async throws {
        for n in 1...6 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let dear: Price = (true, { _, _ in 0.30 })
        var report = await run(model, day: first, price: dear)
        XCTAssertEqual(report.requests, 3, "a fourth request could pass the cap")
        XCTAssertEqual(report.stopped, "the cap")
        XCTAssertEqual(ledger.olderSpent, 0.90, accuracy: 0.0001)
        report = await run(model, day: first + 40, price: dear)
        XCTAssertEqual(report.requests, 0, "the cap of the older calls is one sum, for good")
        XCTAssertEqual(report.stopped, "the cap")
        try call("new", day: first + 41)
        report = await run(model, day: first + 41.5, price: dear)
        XCTAssertEqual(model.callIDs.last, "new")
        XCTAssertEqual(report.requests, 1)
        XCTAssertEqual(ledger.olderSpent, 0.90, accuracy: 0.0001)
    }

    func testTheSpendIsTheLargerOfTheLogAndTheEstimate() async throws {
        for n in 1...3 { try call("c\(n)", day: first - Double(n)) }
        let seen = SmallTalkCounter()
        // What the provider billed (a reply can hold thinking that the step cannot see) counts when it is more.
        let report = await run(SmallTalkStubModel(facts: [trip]), day: first, logged: { id, _ in
            seen.next()
            return ["c1": 0.80, "c2": 0.30][id]
        })
        XCTAssertEqual(seen.value, 2)
        XCTAssertEqual(report.requests, 2)
        XCTAssertEqual(report.stopped, "the cap")
        XCTAssertEqual(ledger.olderSpent, 1.10, accuracy: 0.0001, "the last request before the cap may pass it by its own cost, never by more")
    }

    func testALateCallHasACapForThirtyDays() async throws {
        await start()
        for n in 1...5 { try call("c\(n)", day: first + Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        let dear: Price = (true, { _, _ in 0.40 })
        // The step was off for a while: these calls ended more than a week ago.
        var report = await run(model, day: first + 20, price: dear)
        XCTAssertEqual(report.requests, 2)
        XCTAssertEqual(report.stopped, "the cap")
        XCTAssertEqual(model.callIDs, ["c5", "c4"], "newest first")
        XCTAssertEqual(ledger.lateSpent(now: t0.addingTimeInterval((first + 20) * 86_400)), 0.80, accuracy: 0.0001)
        XCTAssertEqual(ledger.olderSpent, 0)
        report = await run(model, day: first + 51, price: dear)
        XCTAssertEqual(report.requests, 2, "thirty days later the cap is whole again")
    }

    func testAnUnknownPriceReadsNoOlderCallAndAFreeModelReadsThem() async throws {
        for n in 1...2 { try call("c\(n)", day: first - Double(n)) }
        let model = SmallTalkStubModel(facts: [trip])
        var report = await run(model, day: first, price: (false, { _, _ in 0 }))
        XCTAssertTrue(model.users.isEmpty, "no cap in dollars can hold")
        XCTAssertEqual(report.stopped, "the price is not known")
        try call("new", day: first + 1)
        report = await run(model, day: first + 1.5, price: (false, { _, _ in 0 }))
        XCTAssertEqual(model.callIDs, ["new"])
        report = await run(model, day: first + 1.6, price: (true, { _, _ in 0 }))
        XCTAssertEqual(model.callIDs, ["new", "c1", "c2"])
        XCTAssertNil(report.stopped)
    }

    func testTheEstimateOfTheOlderCallsSendsNothing() async throws {
        for n in 1...12 { try call("c\(n)", day: first - Double(n)) }
        try call("old", day: first - 91)
        var quiet = SmallTalkCalls.call("quiet", day: first - 3)
        quiet.utterances = quiet.utterances.filter { $0.speakerKey == "me:A" }
        try save(quiet)
        let now = t0.addingTimeInterval(first * 86_400)
        let e = SmallTalkRunner.estimate(paths: paths, owner: "Avery Webb", now: now, price: (true, { input, output in Double(input + output) / 1_000_000 }))
        XCTAssertEqual(e.calls, 13)
        XCTAssertEqual(e.requests, 12, "a call with nobody to read sends nothing")
        let dollars = try XCTUnwrap(e.dollars)
        XCTAssertGreaterThan(dollars, 12 * 300 / 1_000_000.0)
        XCTAssertLessThan(dollars, 12 * 2_500 / 1_000_000.0)
        XCTAssertNil(SmallTalkRunner.estimate(paths: paths, owner: "Avery Webb", now: now, price: (false, { _, _ in 0 })).dollars, "not known is not $0")
        XCTAssertNil(ledger.since, "an estimate starts nothing")
        // After the fill, nothing is still to read.
        _ = await run(SmallTalkStubModel(facts: []), day: first)
        let later = SmallTalkRunner.estimate(paths: paths, owner: "Avery Webb", now: now.addingTimeInterval(5 * 86_400), price: cheap)
        XCTAssertEqual([later.calls, later.requests], [0, 0])
    }

    func testTheLoggedSpendOfACallIsItsPersonaPurposeRequestsFromATimeOn() {
        let usage = UsageLog(directory: paths.usage)
        let from = t0.addingTimeInterval(100)
        func event(_ call: String, _ purpose: UsageEvent.Purpose, at: TimeInterval, _ dollars: Double) {
            var e = UsageEvent(date: t0.addingTimeInterval(at), callID: call, service: .claude, purpose: purpose, model: "a-model")
            e.costUSD = dollars
            usage.record(e)
        }
        let logged = SmallTalkRunner.logged(usage)
        XCTAssertNil(logged("c1", from), "nothing logged is not $0")
        event("c1", .persona, at: 50, 1)
        event("c1", .summary, at: 150, 2)
        event("c2", .persona, at: 150, 4)
        XCTAssertNil(logged("c1", from))
        event("c1", .persona, at: 100, 0.02)
        event("c1", .persona, at: 160, 0.03)
        XCTAssertEqual(try XCTUnwrap(logged("c1", from)), 0.05, accuracy: 0.0001)
    }

    // MARK: Failures

    func testAFailureLeavesTheCallDueAndAThirdLeavesItOut() async throws {
        await start()
        try call("c1", day: first + 1)
        let down = SmallTalkStubModel(facts: [], error: SmallTalkStubModel.Down())
        var report = await run(down, day: first + 1.1)
        XCTAssertEqual(report.stopped, "an error")
        XCTAssertEqual(report.calls, 0)
        XCTAssertEqual(ledger.failures["c1"], 1)
        XCTAssertFalse(ledger.wasRead("c1"))
        _ = await run(down, day: first + 1.2)
        report = await run(down, day: first + 1.3)
        XCTAssertTrue(ledger.wasRead("c1"), "left out, so it cannot stop each run")
        XCTAssertNil(ledger.failures["c1"])
        XCTAssertEqual(down.users.count, 3)
        _ = await run(down, day: first + 1.4)
        XCTAssertEqual(down.users.count, 3)
    }

    func testAReplyInAnotherShapeLeavesTheCallOutWithNoneOfItsFactsOfBefore() async throws {
        await start()
        var r = try call("c1", day: first + 1)
        _ = await run(SmallTalkStubModel(facts: [trip]), day: first + 1.1)
        XCTAssertEqual(store.facts(of: sam.id.rawValue).count, 1)
        r.utterances[0].text = "Hello Sam, how are you? Any plans for the holidays?"
        try save(r)
        let odd = SmallTalkStubModel(facts: [], error: SummaryError.malformed)
        let report = await run(odd, day: first + 1.2)
        XCTAssertNil(report.stopped)
        XCTAssertTrue(store.facts(of: sam.id.rawValue).isEmpty)
        _ = await run(odd, day: first + 1.3)
        XCTAssertEqual(odd.users.count, 1, "asking again gives the same")
    }

    func testAModelWithASmallContextWaits() async throws {
        await start()
        try call("c1", day: first + 1)
        let small = SmallContextModel()
        let report = await run(small, day: first + 1.1)
        XCTAssertEqual(report.stopped, "the model's context is too small")
        XCTAssertEqual(small.requests, 0)
        XCTAssertFalse(ledger.wasRead("c1"))
    }

    func testAFileOfALaterBuildIsLeftAndTheCallIsStillRead() async throws {
        await start()
        try call("c1", day: first + 1)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let file = store.directory.appendingPathComponent("\(sam.id.rawValue).json")
        let newer = Data(#"{"version":9,"person":"\#(sam.id.rawValue)","facts":[],"deleted":[]}"#.utf8)
        try newer.write(to: file)
        let model = SmallTalkStubModel(facts: [trip])
        let report = await run(model, day: first + 1.1)
        XCTAssertEqual([report.calls, report.facts], [1, 0])
        XCTAssertEqual(try Data(contentsOf: file), newer)
        _ = await run(model, day: first + 1.2)
        XCTAssertEqual(model.users.count, 1, "a paid request is not sent again at each run")
    }

    // MARK: A meeting that goes

    func testADeletedMeetingsFactsMarksAndLedgerLineGoAndTheStepCanRunTwice() async throws {
        let r = try writtenCall(in: paths)
        let other = try call("20270301-100000", day: 2)
        let mine = SmallTalkFact(person: sam.id.rawValue, callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[1]),
                                 text: "Sam walks the zebra crossing each day.", kind: .hobby)
        let gone = SmallTalkFact(person: sam.id.rawValue, callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[3]),
                                 text: "Sam keeps bees.", kind: .pet)
        let stays = SmallTalkFact(person: sam.id.rawValue, callID: other.id, date: other.start, pointer: PersonaPointer(callID: other.id, utterance: other.utterances[1]),
                                  text: "Sam flies to Italy in January.", kind: .trip)
        try store.add([mine, gone, stays])
        try store.delete(factID: gone.id)
        var l = SmallTalkLedger()
        l.calls = [r.id: "v1|x", other.id: "v1|y"]
        l.save(to: store.directory)

        let actions = CallForget.Actions(coach: { _ in }, stopShares: { _ in }, backup: { _ in true }, removeFolder: { _ in true })
        let lib = VoiceLibrary(directory: paths.voices)
        for purpose in [CallForget.Purpose.delete, .delete] {
            let done = try await CallForget.run(.coach, callID: r.id, purpose: purpose, paths: paths, library: lib, ownerName: "Avery Webb", actions: actions, now: t0)
            XCTAssertTrue(done)
            XCTAssertEqual(store.facts(of: sam.id.rawValue).map(\.id), [stays.id])
            XCTAssertEqual(try XCTUnwrap(store.load(sam.id.rawValue)).deleted, [], "the marks of the meeting go with it")
            XCTAssertEqual(ledger.calls, [other.id: "v1|y"])
        }
    }

    func testAMeetingThatGoesDuringItsRequestKeepsNoFact() async throws {
        await start()
        try call("c1", day: first + 1)
        try call("c2", day: first + 1.5)
        let model = SmallTalkStubModel(facts: [trip])
        let audio = paths.audio
        // The owner deletes the newer meeting while its request is out; the other one gets a mark for another profile.
        model.during = { id in
            guard id == "c2" else { return }
            try? FileManager.default.removeItem(at: audio.appendingPathComponent("c2"))
            var other = try! CallRecord.load(from: audio.appendingPathComponent("c1"))
            other.moveTo = "work"
            try! other.save(to: audio.appendingPathComponent("c1"))
        }
        let report = await run(model, day: first + 2)
        XCTAssertEqual(model.callIDs, ["c2"], "a meeting marked for another profile is not sent")
        XCTAssertEqual([report.requests, report.calls, report.facts], [1, 0, 0])
        XCTAssertTrue(store.people().isEmpty, "the removal ran before the reply: nothing may come after it")
        XCTAssertFalse(ledger.wasRead("c2"))
    }

    func testAMovedMeetingTakesItsSmallTalk() async throws {
        let r = try writtenCall(in: paths)
        try store.add([SmallTalkFact(person: sam.id.rawValue, callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[1]),
                                     text: "Sam walks the zebra crossing each day.", kind: .hobby)])
        let actions = CallForget.Actions(coach: { _ in }, stopShares: { _ in }, backup: { _ in true }, removeFolder: { _ in true })
        for purpose in [CallForget.Purpose.move(gone: [], went: nil), .cut([])] {
            let done = try await CallForget.run(.coach, callID: r.id, purpose: purpose, paths: paths, library: VoiceLibrary(directory: paths.voices),
                                                ownerName: "Avery Webb", actions: actions, now: t0)
            XCTAssertTrue(done)
            XCTAssertTrue(store.people().isEmpty)
        }
    }

    func testAStopBeforeTheSmallTalkGoesOnAtTheNextRun() async throws {
        let r = try writtenCall(in: paths)
        try store.add([SmallTalkFact(person: sam.id.rawValue, callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[1]),
                                     text: "Sam walks the zebra crossing each day.", kind: .hobby)])
        let actions = CallForget.Actions(coach: { _ in }, stopShares: { _ in }, backup: { _ in true }, removeFolder: { _ in true })
        let lib = VoiceLibrary(directory: paths.voices)
        var labels: [String] = []
        do {
            _ = try await CallForget.run(.coach, callID: r.id, purpose: .delete, paths: paths, library: lib, ownerName: "Avery Webb", actions: actions, now: t0) {
                labels.append($0)
                if $0 == "coach: the small talk" { throw MoveStop() }
            }
            XCTFail("the stop did not come")
        } catch is MoveStop {}
        XCTAssertEqual(labels.last, "coach: the small talk")
        XCTAssertEqual(store.facts(of: sam.id.rawValue).count, 1)
        let done = try await CallForget.run(.coach, callID: r.id, purpose: .delete, paths: paths, library: lib, ownerName: "Avery Webb", actions: actions, now: t0)
        XCTAssertTrue(done)
        XCTAssertTrue(store.people().isEmpty)
    }

    func testADiscardedCallInAWorkerTakesItsSmallTalk() throws {
        let r = try writtenCall(in: paths)
        try store.add([SmallTalkFact(person: sam.id.rawValue, callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[1]),
                                     text: "Sam walks the zebra crossing each day.", kind: .hobby)])
        ProfileWorker.forget(r, paths: paths, archive: nil)
        XCTAssertTrue(store.people().isEmpty)
    }
}

private final class SmallTalkCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    @discardableResult
    func next() -> Int { lock.withLock { count += 1; return count } }
    var value: Int { lock.withLock { count } }
}

/// An on-device model whose context cannot hold the lines of a call.
private final class SmallContextModel: ContextLimitedModel, @unchecked Sendable {
    var requests = 0
    func contextTokens() async -> Int { 900 }
    func tokenCount(_ text: String) async -> Int { text.count / 4 }
    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        requests += 1
        throw SummaryError.malformed
    }
    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}
