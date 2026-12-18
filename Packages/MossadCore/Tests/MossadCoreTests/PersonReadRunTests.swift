import XCTest
@testable import MossadCore

/// Who is due for a read, the estimate and the owner's yes, the run, "Not right", and what the page shows.
final class PersonReadRunTests: XCTestCase {
    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func bar(_ calls: Int) -> PersonReadBar { PersonReadBar(calls: calls, days: calls, talkSeconds: 4000) }
    private func read(calls: Int, daysAgo: Double, style: Int = 3) -> PersonBrief {
        PersonBrief(headline: "H", sections: [], calls: calls, updated: now.addingTimeInterval(-daysAgo * 86_400), style: style)
    }

    // MARK: The cadence

    func testAPersonOverTheBarWithNoReadOfNowIsDueForAFirstRead() {
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: nil, now: now), .first)
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(6), brief: read(calls: 6, daysAgo: 1, style: 2), entry: nil, now: now), .first, "a read of the older style is no read")
        XCTAssertNil(PersonReadBacklog.due(bar: bar(4), brief: nil, entry: nil, now: now), "under the bar")
    }

    func testAReadIsWrittenAgainAfterThreeMoreCallsOrFourteenDaysWithOne() {
        XCTAssertNil(PersonReadBacklog.due(bar: bar(8), brief: read(calls: 6, daysAgo: 5), entry: nil, now: now))
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(9), brief: read(calls: 6, daysAgo: 5), entry: nil, now: now), .again)
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(7), brief: read(calls: 6, daysAgo: 14), entry: nil, now: now), .again)
        XCTAssertNil(PersonReadBacklog.due(bar: bar(7), brief: read(calls: 6, daysAgo: 13), entry: nil, now: now))
        XCTAssertNil(PersonReadBacklog.due(bar: bar(6), brief: read(calls: 6, daysAgo: 60), entry: nil, now: now), "no new call: nothing new to read")
    }

    func testATryThatGaveNoReadWaitsForThreeMoreCalls() {
        let tried = PersonReadLedger.Entry(date: now.addingTimeInterval(-86_400), calls: 6, result: .tooFew)
        XCTAssertNil(PersonReadBacklog.due(bar: bar(8), brief: nil, entry: tried, now: now))
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(9), brief: nil, entry: tried, now: now), .first)
        // A newer try than the read: the read stays and the next try waits for its calls.
        XCTAssertNil(PersonReadBacklog.due(bar: bar(10), brief: read(calls: 6, daysAgo: 30), entry: PersonReadLedger.Entry(date: now, calls: 9, result: .tooFew), now: now))
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(12), brief: read(calls: 6, daysAgo: 30), entry: PersonReadLedger.Entry(date: now, calls: 9, result: .tooFew), now: now), .again)
        // A request that failed is tried again after most of a day.
        let failed = PersonReadLedger.Entry(date: now.addingTimeInterval(-3600), calls: 6, result: .failed)
        XCTAssertNil(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: failed, now: now))
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: failed, now: now.addingTimeInterval(20 * 3600)), .first)
    }

    func testTheDueListHasFirstReadsFirstAndThePersonWithTheMostCallsFirst() {
        var f = ReadFixture.samOverTheBar()
        for i in 0..<8 { f.usual("a\(i)", daysAgo: Double(i + 1), with: "Ana Ruiz") }
        for i in 0..<9 { f.usual("l\(i)", daysAgo: Double(i + 1), with: "Lee Park") }
        var profile = CoachProfile()
        profile.setBrief(read(calls: 6, daysAgo: 1), for: "Lee Park", people: f.saved)
        let due = PersonReadBacklog.due(context: f.context(), profile: profile, ledger: PersonReadLedger(), now: now)
        XCTAssertEqual(due.map(\.name), ["Ana Ruiz", "Sam Carter", "Lee Park"])
        XCTAssertEqual(due.map(\.due), [.first, .first, .again])
    }

    // MARK: The estimate and the yes

    private func estimate(_ people: Int, dollars: Double, known: Bool = true, free: Bool = false, model: String = "m1") -> PersonReadBacklog.Estimate {
        PersonReadBacklog.Estimate(people: people, inputTokens: 1000, outputTokens: 100, dollars: dollars, priceKnown: known, free: free, model: model)
    }

    func testTheFirstRoundNeverStartsByItself() {
        let ledger = PersonReadLedger()
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 0.02), now: now), .wait(.needsYes(people: 4, dollars: 0.02, model: "m1")),
                       "also a cheap one")
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 0, free: true), now: now), .wait(.free(people: 4, model: "m1")))
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 0, known: false), now: now), .wait(.unknownPrice(people: 4, model: "m1")))
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(0, dollars: 0), now: now), .done)
        XCTAssertEqual(PersonReadBacklog.Wait.needsYes(people: 4, dollars: 3.2, model: "m1").text,
                       "Mossad can write a read of how 4 people think, from the calls it already read. Once, with m1, that costs about $3.20.")
        XCTAssertEqual(PersonReadBacklog.Wait.needsYes(people: 1, dollars: 0.4, model: "m1").text,
                       "Mossad can write a read of how 1 person thinks, from the calls it already read. Once, with m1, that costs about $0.40.")
        XCTAssertEqual(PersonReadBacklog.Wait.capReached(people: 2, spent: 4, cap: 4).text, "2 people still wait for a read: $4.00 of the $4.00 you agreed to is spent.")
    }

    func testTheYesGivesACapForItsModelAndTheRoundStopsAtIt() {
        var ledger = PersonReadBacklog.approved(PersonReadLedger(), estimate: estimate(4, dollars: 3.2), now: now)
        XCTAssertEqual(ledger.approval?.cap, 4.0, "the estimate and a quarter")
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 3.2), now: now), .write(dollars: 4.0, people: nil))
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 3.2, model: "m2"), now: now), .wait(.needsYes(people: 4, dollars: 3.2, model: "m2")),
                       "another model asks again")
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(4, dollars: 3.2), now: now.addingTimeInterval(31 * 86_400)),
                       .wait(.needsYes(people: 4, dollars: 3.2, model: "m1")), "a yes holds 30 days")
        ledger.spent = 4.0
        XCTAssertEqual(PersonReadBacklog.decide(ledger: ledger, estimate: estimate(1, dollars: 0.8), now: now), .wait(.capReached(people: 1, spent: 4.0, cap: 4.0)))
        // An unknown price: the yes is a number of people.
        let counted = PersonReadBacklog.approved(PersonReadLedger(), estimate: estimate(4, dollars: 0, known: false), now: now)
        XCTAssertEqual(counted.approval?.people, 4)
        XCTAssertEqual(PersonReadBacklog.decide(ledger: counted, estimate: estimate(4, dollars: 0, known: false), now: now), .write(dollars: nil, people: 4))
        // After the first round, a read is written with no question.
        var done = PersonReadLedger()
        done.firstRoundDone = true
        XCTAssertEqual(PersonReadBacklog.decide(ledger: done, estimate: estimate(2, dollars: 9), now: now), .write(dollars: nil, people: nil))
    }

    func testTheEstimateIsFromThePacksAndSendsNothing() {
        var f = ReadFixture.samOverTheBar()
        for i in 0..<3 { f.usual("a\(i)", daysAgo: Double(i + 1), with: "Ana Ruiz") }
        let c = f.context()
        let due = PersonReadBacklog.due(context: c, profile: CoachProfile(), ledger: PersonReadLedger(), now: now)
        let e = PersonReadBacklog.estimate(candidates: due, context: c, profile: CoachProfile(), model: "claude-sonnet-4-5", service: .claude, now: now)
        XCTAssertEqual(e.people, 1, "Ana is under the bar")
        // From the real pack, as an upper bound: measured requests had about 2.7 characters for a token, and the
        // reply of a person's request stays under 16,000 tokens.
        let request = PersonReadPrompt.writerSystem.count + PersonReadPrompt.writerUser(f.evidence()!).count
        XCTAssertEqual(e.inputTokens, Int((Double(request) / 2.6).rounded(.up)))
        XCTAssertEqual(e.outputTokens, 16_000)
        XCTAssertEqual([PersonReadBacklog.charactersPerToken, Double(PersonReadBacklog.outputTokens)], [2.6, 16_000])
        XCTAssertTrue(e.priceKnown)
        XCTAssertGreaterThan(e.dollars, 0)
        XCTAssertEqual(e.dollars, PersonReadBacklog.price(service: .claude, model: "claude-sonnet-4-5").cost(e.inputTokens, e.outputTokens), accuracy: 0.000_001)
        let local = PersonReadBacklog.estimate(candidates: due, context: c, profile: CoachProfile(), model: "llama", service: .local, now: now)
        XCTAssertTrue(local.free)
        XCTAssertEqual(local.dollars, 0)
    }

    // MARK: The run

    /// The fixture on disk: the records, the people, the persona files, and the persona ledger.
    private func write(_ f: ReadFixture) throws {
        try paths.ensureDirectories()
        for r in f.records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(f.people)
        let store = PersonaStore(paths: paths)
        for p in f.personas.values { try store.save(p) }
        f.ledger.save(to: store.directory)
    }

    /// `width` 1: a test of the order of the people, one request at a time. The tests of several requests at the
    /// same time are `PersonReadParallelTests`.
    private func run(_ model: ReadStubModel, live: Bool = false, width: Int = PersonReadRun.width,
                     spent: @escaping @Sendable (Date) -> Double = { _ in 0 }) async -> PersonReadRun.Outcome {
        let live = live
        return await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, width: width,
                                       now: { ReadFixture.now }, spent: spent, isLive: { live })
    }

    func testTheFirstRoundWaitsForTheYesThenWritesAndSavesTheRead() async throws {
        try write(ReadFixture.samOverTheBar())
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model)
        XCTAssertTrue(model.requests.isEmpty, "no request before the owner's yes")
        guard case .wait(.needsYes(let people, let dollars, _)) = out.decision else { return XCTFail("\(out.decision)") }
        XCTAssertEqual(people, 1)
        XCTAssertEqual(out.estimate?.dollars, dollars)
        XCTAssertNotNil(out.note)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)

        let state = PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        XCTAssertEqual(state.estimate.people, 1)
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        out = await run(model)
        XCTAssertEqual(out.tried, 1)
        XCTAssertEqual(out.written, 1)
        XCTAssertEqual(out.requests, 1)
        XCTAssertEqual(out.decision, .done)
        XCTAssertNil(out.note)
        let profile = try CoachProfile.load(from: paths.coach)
        let brief = try XCTUnwrap(profile.people["Sam Carter"]?.brief)
        XCTAssertEqual(brief.style, 3)
        XCTAssertEqual(brief.headline, "Sam decides only after Sam has seen the earlier case.")
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(ledger.firstRoundDone)
        XCTAssertEqual(ledger.people.values.map(\.result), [.written])
        // Nothing is due now, and nothing is sent.
        out = await run(model)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(out.tried, 0)
    }

    /// Sam and `more` other people, each over the bar with 6 read calls.
    private func people(_ more: Int) -> ReadFixture {
        var f = ReadFixture.samOverTheBar()
        let names = ["Kit Moss", "Rae Lind", "Jo Frey", "Max Hale", "Ida Voss", "Ned Crane", "Uma Bell", "Cal Reyes", "Fay Hart", "Gus Lane", "Pia Dunn", "Ty Marsh"]
        f.more = names.prefix(more).map { ReadFixture.person($0) }
        for (n, p) in f.more.enumerated() {
            for i in 0..<6 { f.keep(f.usual("o\(n)x\(i)", daysAgo: Double(10 + i * 7), with: p.displayName, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: p) }
        }
        return f
    }

    func testAfterTheYesTheFirstRoundGoesThroughEveryPersonInOneRun() async throws {
        try write(people(12))
        var state = PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        XCTAssertEqual(state.estimate.people, 13)
        XCTAssertNil(state.progress, "nothing runs before the yes")
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        state = PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        XCTAssertEqual(state.progress, PersonReadBacklog.Progress(done: 0, of: 13))

        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        final class Seen: @unchecked Sendable { var all: [PersonReadBacklog.Progress] = [] }
        let seen = Seen()
        var out = await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: { ReadFixture.now },
                                          spent: { _ in 0 }, isLive: { false }, progress: { seen.all.append($0) })
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.tried, 13)
        XCTAssertEqual(out.written, 13)
        XCTAssertEqual(model.requests.count, 13, "one request for each person, in one run")
        XCTAssertEqual(seen.all.map(\.done), Array(0...13))
        XCTAssertEqual(Set(seen.all.map(\.of)), [13])
        XCTAssertEqual(out.progress, PersonReadBacklog.Progress(done: 13, of: 13))
        XCTAssertEqual(out.decision, .done)
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(ledger.firstRoundDone)
        XCTAssertEqual(ledger.firstPeople, 13)
        XCTAssertEqual(CoachProfile.peek(in: paths.coach).people.values.filter { $0.brief?.style == 3 }.count, 13)

        // A second run after the round sends nothing.
        out = await run(model)
        XCTAssertEqual(model.requests.count, 13)
        XCTAssertEqual(out.tried, 0)
        XCTAssertNil(out.progress)
        XCTAssertNil(PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now).progress)
        XCTAssertEqual(PersonReadBacklog.Progress(done: 4, of: 13).text, "The coach is writing the reads: 4 of 13 people done.")
    }

    func testACallStopsTheFirstRoundAndTheNextRunGoesOnWithTheNextPerson() async throws {
        try write(people(12))
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model, live: true)
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertTrue(model.requests.isEmpty)

        // The call starts after person 4: the check at the start and 4 checks say no, the next says yes.
        final class Checks: @unchecked Sendable { var count = 0 }
        let checks = Checks()
        out = await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, width: 1, watch: nil,
                                      now: { ReadFixture.now }, spent: { _ in 0 }, isLive: { checks.count += 1; return checks.count > 5 })
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual(out.tried, 4)
        XCTAssertEqual(model.requests.count, 4)
        XCTAssertEqual(out.progress, PersonReadBacklog.Progress(done: 4, of: 13))
        let first = PersonReadLedger.load(from: paths.coach)
        XCTAssertFalse(first.firstRoundDone)
        XCTAssertEqual(first.people.count, 4)
        XCTAssertEqual(PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now).progress,
                       PersonReadBacklog.Progress(done: 4, of: 13))

        // The next run starts at person 5 and sends nothing for the first 4 again.
        out = await run(model, width: 1)
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.tried, 9)
        XCTAssertEqual(model.requests.count, 13)
        let after = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(after.firstRoundDone)
        XCTAssertEqual(after.people.count, 13)
        for (id, entry) in first.people { XCTAssertEqual(after.people[id], entry) }
    }

    func testTheCoachTurnedOffStopsTheRoundAndOneFailureDoesNot() async throws {
        try write(people(3))
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        final class Checks: @unchecked Sendable { var count = 0 }
        let checks = Checks()
        var out = await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, width: 1, watch: nil,
                                          now: { ReadFixture.now }, spent: { _ in 0 }, isLive: { false }, isOn: { checks.count += 1; return checks.count <= 1 })
        XCTAssertEqual(out.stopped, "the coach is off")
        XCTAssertEqual(out.tried, 1)
        // One request that fails is remembered and the round goes on; two in a row stop the run, and the others stay due.
        model.failsAt = [2]
        out = await run(model, width: 1)
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.tried, 3)
        XCTAssertEqual(out.failed, 1)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.values.filter { $0.result == .failed }.count, 1)
    }

    func testTwoFailuresInARowStopTheRunAndTheOthersStayDue() async throws {
        try write(people(3))
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.fails = true
        let out = await run(model, width: 1)
        XCTAssertEqual(out.stopped, "an error")
        XCTAssertEqual(out.tried, 2)
        XCTAssertEqual(model.requests.count, 2)
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.people.count, 2)
        XCTAssertFalse(ledger.firstRoundDone, "two people were not tried")
    }

    func testThreeRewritesForARun() async throws {
        let f = people(4)
        try write(f)
        // Everybody has a read from the first round, and 3 calls more since it.
        var profile = CoachProfile()
        for p in [f.sam] + f.more { profile.setBrief(read(calls: 3, daysAgo: 5), for: p.displayName, people: f.saved) }
        try profile.save(to: paths.coach)
        var ledger = PersonReadLedger()
        ledger.firstRoundDone = true
        ledger.approval = PersonReadLedger.Approval(date: now, model: "claude-sonnet-4-5", cap: 20, people: nil)
        ledger.save(to: paths.coach)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model)
        XCTAssertEqual(out.tried, PersonReadBacklog.perRun)
        XCTAssertNil(out.progress, "no round runs")
        XCTAssertEqual(out.written, 3)
        XCTAssertEqual(model.requests.count, 3)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).rewrites.count, 3)
        out = await run(model)
        XCTAssertEqual(out.tried, 2)
        XCTAssertEqual(model.requests.count, 5)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.values.filter { $0.result == .written }.count, 5)
    }

    func testAnAnswerWithNoPointToShowSavesNothingAndWaitsForThreeMoreCalls() async throws {
        try write(ReadFixture.samOverTheBar())
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        // The writer found no pattern yet, and one point has lines of one call only.
        let model = ReadStubModel(writer: ["headline": ReadStubModel.insight("", []), "thinks": [ReadStubModel.insight(PersonReadWriterTests.good, ["C1L1", "C1L2"])]])
        var out = await run(model)
        XCTAssertEqual(out.tried, 1)
        XCTAssertEqual(out.written, 0)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.people.values.first, PersonReadLedger.Entry(date: now, calls: 6, result: .tooFew))
        XCTAssertTrue(ledger.firstRoundDone, "everybody was tried")
        out = await run(model)
        XCTAssertEqual(out.tried, 0, "asked again only after the next 3 calls")
    }

    func testTheFirstRoundStopsAtTheCapAndAFailedRequestIsRemembered() async throws {
        try write(ReadFixture.samOverTheBar())
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        // The log already shows more than the yes gave.
        var out = await run(model, spent: { _ in 50 })
        XCTAssertEqual(out.stopped, "the cap")
        XCTAssertTrue(model.requests.isEmpty)
        guard case .wait(.capReached) = out.decision else { return XCTFail("\(out.decision)") }
        model.fails = true
        out = await run(model)
        XCTAssertEqual(out.failed, 1)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.values.first?.result, .failed)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
    }

    func testAReplyCutOffTwiceIsAFailureForTwentyHoursAndBothTriesAreInTheLog() async throws {
        try write(ReadFixture.samOverTheBar())
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        let usage = UsageLog(directory: tempDirectory())
        model.log = usage
        model.tokens = (input: 200_000, output: 64_000, model: "claude-sonnet-4-5")
        model.cutOffAt = [1, 2]
        var out = await run(model)
        XCTAssertEqual([out.tried, out.failed, out.written], [1, 1, 0])
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertEqual(usage.all().map(\.outputTokens), [64_000, 64_000], "the owner paid for both tries")
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.people.values.first, PersonReadLedger.Entry(date: now, calls: 6, result: .failed, failures: 1))
        XCTAssertEqual(PersonReadBacklog.retryHours, 20)
        out = await run(model)
        XCTAssertEqual(out.tried, 0, "not again in the same day")
        XCTAssertEqual(model.requests.count, 2)
        // One cut-off costs the person nothing: the second answer is the read.
        try write(ReadFixture.samOverTheBar())
        try? FileManager.default.removeItem(at: paths.coach.appendingPathComponent(PersonReadLedger.fileName))
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        model.cutOffAt = [3]
        out = await run(model)
        XCTAssertEqual([out.tried, out.failed, out.written, out.requests], [1, 0, 1, 2])
        XCTAssertEqual(model.requests.count, 4)
    }

    func testTheOwnersReadIsNotTouchedByTheRun() async throws {
        try write(ReadFixture.samOverTheBar())
        var profile = CoachProfile()
        profile.people["Avery Webb"] = CoachPerson(note: "", calls: 0, lastSeen: now)
        profile.people["Avery Webb"]!.brief = PersonBrief(headline: "OWNER READ", sections: [], calls: 9, updated: now, style: 2)
        try profile.save(to: paths.coach)
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let out = await run(ReadStubModel(writer: PersonReadWriterTests.draft()))
        XCTAssertEqual(out.written, 1)
        let after = try CoachProfile.load(from: paths.coach)
        XCTAssertEqual(after.people["Avery Webb"]?.brief, profile.people["Avery Webb"]?.brief)
        XCTAssertEqual(after.withoutCoachData(on: CoachPeople.read(paths: paths)).people["Avery Webb"]?.brief?.headline, "OWNER READ")
    }

    // MARK: The owner's hand

    private func profileWithRead() -> (CoachProfile, PersonBrief, ReadFixture) {
        let f = ReadFixture.samOverTheBar()
        let insight = PersonBrief.Point(text: "A short yes from Sam means Sam is listening.", moments: [])
        let other = PersonBrief.Point(text: "Sam asks who has done it before.", moments: [])
        let advice = PersonBrief.Point(text: "Wait for Sam to say the plan back.", moments: [], say: "Ask Sam to say it back.", restsOn: insight.id)
        let brief = PersonBrief(headline: "Sam decides after the earlier case.", sections: [
            PersonBrief.Section(title: "How Sam thinks", points: [insight, other]), PersonBrief.Section(title: "How to engage them", points: [advice]),
        ], calls: 6, updated: now)
        var profile = CoachProfile()
        profile.setBrief(brief, for: "Sam Carter", people: f.saved)
        return (profile, brief, f)
    }

    func testNotRightRemovesThePointWithItsAdviceAndTellsTheNextRead() throws {
        var (profile, brief, f) = profileWithRead()
        let id = try XCTUnwrap(brief.sections[0].points[0].id)
        XCTAssertTrue(profile.notRight(point: id, of: "Sam Carter", people: f.saved, now: now))
        let after = try XCTUnwrap(profile.people["Sam Carter"]?.brief)
        XCTAssertEqual(after.sections.map(\.title), ["How Sam thinks"], "the advice that rested on it went, and its section with it")
        XCTAssertEqual(after.sections[0].points.map(\.text), ["Sam asks who has done it before."])
        XCTAssertEqual(after.headline, brief.headline)
        let no = try XCTUnwrap(profile.readRejections?.last)
        XCTAssertEqual(no.text, "A short yes from Sam means Sam is listening.")
        XCTAssertEqual(no.person, f.samID)
        XCTAssertEqual(no.date, now)
        XCTAssertTrue(profile.questions.isEmpty, "it is no question of the coach's: it has its own list")
        // The next pack names it, and code drops it if the writer brings it back.
        let e = try XCTUnwrap(f.evidence(profile: profile))
        XCTAssertEqual(e.notTrue, ["A short yes from P1 means P1 is listening."])
        let back = PersonReadDraft.Point(id: "T1", section: .thinks, text: "A short yes from P1 means that P1 is listening.", cites: ["C1L1", "C2L1", "C3L1"])
        XCTAssertEqual(PersonReadRules.verify(PersonReadDraft(points: [back]), evidence: e).dropped.map(\.reason), [.notRight])
        XCTAssertFalse(profile.notRight(point: id, of: "Sam Carter", people: f.saved, now: now), "it is gone")
        XCTAssertEqual(profile.readRejections?.count, 1)
        XCTAssertFalse(profile.notRight(point: "r0000000000", of: "Lee Park", people: f.saved, now: now))
    }

    func testNotRightOnTheHeadlinePutsTheNextInsightInItsPlace() throws {
        var (profile, brief, f) = profileWithRead()
        XCTAssertTrue(profile.notRight(point: PersonBrief.Point.id(of: brief.headline), of: "Sam Carter", people: f.saved, now: now))
        let after = try XCTUnwrap(profile.people["Sam Carter"]?.brief)
        XCTAssertEqual(after.headline, "A short yes from Sam means Sam is listening.")
        XCTAssertEqual(after.sections[0].points.map(\.text), ["Sam asks who has done it before."])
        XCTAssertEqual(after.sections[1].points[0].restsOn, PersonBrief.Point.id(of: after.headline), "the advice still names its insight")
        XCTAssertEqual(profile.readRejections?.map(\.text), ["Sam decides after the earlier case."])
    }

    func testNotRightReachesTheReadsOwnPromptAndNoOtherPrompt() throws {
        var (profile, brief, f) = profileWithRead()
        // A conclusion of the coach's that the owner called not true stays where it was, in both prompts.
        var q = CoachQuestion(statement: "Sam reports to you.", kind: .relationship, evidence: "", callID: nil, at: nil, asked: now)
        q.status = .rejected
        q.person = f.samID
        profile.questions = [q]
        XCTAssertTrue(profile.notRight(point: try XCTUnwrap(brief.sections[0].points[0].id), of: "Sam Carter", people: f.saved, now: now))

        // The review of any call: the call with Sam, and a call that Sam was not in.
        for record in [f.records[0], f.usual("x1", daysAgo: 1, with: "Lee Park")] {
            let review = CoachPrompt.user(record: record, owner: ReadFixture.owner, profile: profile, saved: f.saved)
            XCTAssertFalse(review.contains("A short yes"), review)
            XCTAssertTrue(review.contains("Not true:\n- Sam reports to you."))
        }
        XCTAssertEqual(CoachPrompt.questionsText(profile, now: now), "Not true:\n- Sam reports to you.")
        XCTAssertFalse(CoachPrompt.system(owner: ReadFixture.owner).contains("A short yes"))

        // The read's own writer gets both, for this person only.
        let writer = PersonReadPrompt.writerUser(try XCTUnwrap(f.evidence(profile: profile)))
        XCTAssertTrue(writer.contains("- A short yes from P1 means P1 is listening."), writer)
        XCTAssertTrue(writer.contains("- P1 reports to you."))
        var other = f
        for i in 0..<6 { other.keep(other.usual("l\(i)", daysAgo: Double(10 + i * 7), with: "Lee Park", title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: other.lee) }
        let lee = try XCTUnwrap(PersonReadEvidence.build(person: other.lee.id.rawValue, context: other.context(), profile: profile))
        XCTAssertEqual(lee.notTrue, [], "a sentence about one person is not for another person's read")
    }

    func testARejectionWithNoPersonIDIsFoundByTheName() throws {
        let (_, brief, f) = profileWithRead()
        // A note from before person ids, on a Mac whose people store does not read.
        var profile = CoachProfile()
        profile.setBrief(brief, for: "Sam Carter")
        XCTAssertTrue(profile.notRight(point: try XCTUnwrap(brief.sections[0].points[1].id), of: "Sam Carter", people: .none, now: now))
        XCTAssertNil(profile.readRejections?.first?.person)
        XCTAssertEqual(profile.readRejections?.first?.name, "Sam Carter")
        XCTAssertEqual(try XCTUnwrap(f.evidence(profile: profile)).notTrue, ["P1 asks who has done it before."])
    }

    func testTheRejectionsAreAdditiveAndComeThroughAnOlderBuildAndTheSync() throws {
        var (profile, brief, f) = profileWithRead()
        let empty = try JSONEncoder.coach.encode(profile)
        XCTAssertFalse(String(decoding: empty, as: UTF8.self).contains("readRejections"), "with none, the file is written as before")
        XCTAssertTrue(profile.notRight(point: try XCTUnwrap(brief.sections[0].points[0].id), of: "Sam Carter", people: f.saved, now: now))
        let data = try JSONEncoder.coach.encode(profile)
        XCTAssertEqual(try JSONDecoder.coach.decode(CoachProfile.self, from: data), profile)

        // An older build reads the file and saves it again without the list. Each merge brings it back.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "readRejections"))
        let old = try JSONDecoder.coach.decode(CoachProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.readRejections)
        XCTAssertEqual(old.merged(with: profile).readRejections, profile.readRejections)
        XCTAssertEqual(profile.merged(with: old).readRejections, profile.readRejections)
        XCTAssertEqual(profile.merged(with: old, takeCoaching: true).readRejections, profile.readRejections)
        XCTAssertEqual(profile.merged(with: profile).readRejections?.count, 1, "never twice")

        // An entry of a later build in another shape is left out; the others stay.
        json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["readRejections"] = (json["readRejections"] as? [Any] ?? []) + [["shape": "new"]]
        XCTAssertEqual(try JSONDecoder.coach.decode(CoachProfile.self, from: JSONSerialization.data(withJSONObject: json)).readRejections, profile.readRejections)
    }

    func testARejectionGoesWithItsPersonAndNeverLeavesForAPersonWhoKeepsNoRead() throws {
        var (profile, brief, f) = profileWithRead()
        XCTAssertTrue(profile.notRight(point: try XCTUnwrap(brief.sections[0].points[0].id), of: "Sam Carter", people: f.saved, now: now))
        var off = f
        off.sam.doNotProfile = true
        XCTAssertNil(profile.withoutCoachData(on: off.saved).readRejections)
        XCTAssertEqual(profile.withoutCoachData(on: f.saved).readRejections?.count, 1)
        // A person whom a moved meeting alone made: nothing about them stays, and a merge brings nothing back.
        let before = profile
        profile.forget(person: f.samID, name: "Sam Carter")
        XCTAssertNil(profile.readRejections)
        XCTAssertNil(profile.merged(with: before).readRejections)
    }

    // MARK: The cap of the rewrites

    private func ledger(cap: Double? = nil, people: Int? = nil, first: Int = 0, rewrites: [(daysAgo: Double, dollars: Double)] = []) -> PersonReadLedger {
        var l = PersonReadLedger()
        l.firstRoundDone = true
        if cap != nil || people != nil { l.approval = PersonReadLedger.Approval(date: now.addingTimeInterval(-90 * 86_400), model: "m1", cap: cap, people: people) }
        l.firstPeople = first
        l.rewrites = rewrites.map { PersonReadLedger.Rewrite(date: now.addingTimeInterval(-$0.daysAgo * 86_400), dollars: $0.dollars) }
        return l
    }

    func testTheRewritesOfThirtyDaysHaveTheLargerOfTwoDollarsAndTheFirstRoundsCap() {
        XCTAssertEqual(PersonReadBacklog.rewriteFloor, 2.0)
        XCTAssertEqual(PersonReadBacklog.rewriteDays, 30.0)
        func room(_ l: PersonReadLedger, known: Bool = true, free: Bool = false) -> PersonReadBacklog.Room {
            PersonReadBacklog.rewriteRoom(ledger: l, priceKnown: known, free: free, now: now)
        }
        XCTAssertEqual(room(ledger(cap: 4.0)), .dollars(4.0))
        XCTAssertEqual(room(ledger(cap: 0.8)), .dollars(2.0), "2 dollars at least")
        XCTAssertEqual(room(ledger()), .dollars(2.0), "with no yes on record, 2 dollars")
        XCTAssertEqual(room(ledger(cap: 4.0, rewrites: [(1, 1.5), (29, 2.0)])), .dollars(0.5))
        XCTAssertEqual(room(ledger(cap: 4.0, rewrites: [(1, 1.5), (31, 2.0)])), .dollars(2.5), "any 30 days: an older read counts no more")
        XCTAssertEqual(room(ledger(cap: 4.0, rewrites: [(1, 3.0), (2, 2.0)])), .dollars(0))
        XCTAssertEqual(room(ledger(cap: 4.0, rewrites: [(1, 9)]), free: true), .unlimited, "a model on this Mac costs nothing")
        // An unknown price: as many people as the first round had, and one run of people at least.
        XCTAssertEqual(room(ledger(first: 7), known: false), .people(7))
        XCTAssertEqual(room(ledger(first: 7, rewrites: [(1, 0), (2, 0), (40, 0)]), known: false), .people(5))
        XCTAssertEqual(room(ledger(first: 1), known: false), .people(PersonReadBacklog.perRun))
        XCTAssertEqual(room(ledger(first: 1, rewrites: [(1, 0), (2, 0), (3, 0), (4, 0)]), known: false), .people(0))
    }

    func testTheLedgerOfAnOlderBuildReadsAndTheListKeepsThirtyDays() throws {
        let old = #"{"people": {}, "spent": 1.5, "firstRoundDone": true}"#
        let l = try JSONDecoder.coach.decode(PersonReadLedger.self, from: Data(old.utf8))
        XCTAssertEqual(l.rewrites, [])
        XCTAssertEqual(l.firstPeople, 0)
        var full = ledger(cap: 4, rewrites: [(1, 1), (45, 2)])
        full.note(rewrite: 0.25, at: now)
        XCTAssertEqual(full.rewrites.map(\.dollars), [1, 0.25], "what is older than the 30 days goes")
        XCTAssertEqual(try JSONDecoder.coach.decode(PersonReadLedger.self, from: JSONEncoder.coach.encode(full)), full)
    }

    func testARewriteStopsAtTheCapWithThePeopleStillDue() async throws {
        var f = ReadFixture.samOverTheBar()
        try write(f)
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model)
        XCTAssertEqual(out.written, 1)
        var l = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(l.firstRoundDone)
        XCTAssertEqual(l.firstPeople, 1)
        XCTAssertEqual(l.rewrites, [], "the first round is no rewrite")
        for i in 0..<3 { f.keep(f.usual("n\(i)", daysAgo: Double(i) + 0.5, title: "Hiring sync", subject: "later \(i)")) }
        try write(f)
        func due() -> [PersonReadBacklog.Due] {
            PersonReadBacklog.due(context: .load(paths: paths, owner: ReadFixture.owner), profile: .peek(in: paths.coach), ledger: .load(from: paths.coach), now: now).map(\.due)
        }
        XCTAssertEqual(due(), [.again])

        // The 30 days are used up: nothing is sent, and Sam stays due.
        let entry = l.people[f.samID]
        l.rewrites = [PersonReadLedger.Rewrite(date: now.addingTimeInterval(-5 * 86_400), dollars: 2.0)]
        l.save(to: paths.coach)
        out = await run(model)
        XCTAssertEqual(out.stopped, "the cap of the rewrites")
        XCTAssertEqual(out.tried, 0)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people[f.samID], entry)
        XCTAssertEqual(due(), [.again])
        XCTAssertEqual(PersonReadRun.capLine(due: 1, room: .dollars(0)), "Person read: the rewrites are at their cap for 30 days, 1 due, $0.00 left")

        // That spend is older than 30 days now: the read is written again, and its dollars are counted.
        l.rewrites = [PersonReadLedger.Rewrite(date: now.addingTimeInterval(-31 * 86_400), dollars: 2.0)]
        l.save(to: paths.coach)
        final class Spend: @unchecked Sendable { var calls = 0 }
        let spend = Spend()
        out = await run(model, spent: { _ in spend.calls += 1; return spend.calls == 1 ? 1.0 : 1.4 })
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.tried, 1)
        XCTAssertEqual(model.requests.count, 2)
        l = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(l.rewrites.count, 1)
        XCTAssertEqual(l.rewrites[0].dollars, 0.4, accuracy: 0.000_1)
        XCTAssertEqual(l.rewrites[0].date, now)
        XCTAssertEqual(l.firstPeople, 1)
        XCTAssertEqual(l.spent, PersonReadLedger.load(from: paths.coach).spent)
    }

    func testARewriteWithAnUnknownPriceIsCountedByPeople() async throws {
        var f = ReadFixture.samOverTheBar()
        for i in 0..<3 { f.keep(f.usual("n\(i)", daysAgo: Double(i) + 0.5, title: "Hiring sync", subject: "later \(i)")) }
        try write(f)
        var profile = CoachProfile()
        profile.setBrief(read(calls: 6, daysAgo: 20), for: "Sam Carter", people: f.saved)
        try profile.save(to: paths.coach)
        var l = ledger(first: 1, rewrites: [(1, 0), (2, 0), (3, 0)])
        l.save(to: paths.coach)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        func go() async -> PersonReadRun.Outcome {
            await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "some-new-model", service: .openrouter, now: { ReadFixture.now },
                                    spent: { _ in 0 }, isLive: { false })
        }
        var out = await go()
        XCTAssertEqual(out.stopped, "the cap of the rewrites")
        XCTAssertTrue(model.requests.isEmpty)
        l.rewrites.removeLast()
        l.save(to: paths.coach)
        out = await go()
        XCTAssertEqual(out.tried, 1)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).rewrites.count, 3)
    }

    // MARK: The page

    func testThePageShowsTheReadOrHowFarItIs() {
        let new = read(calls: 6, daysAgo: 1)
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: bar(6), brief: new), .read(new))
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: bar(3), brief: read(calls: 3, daysAgo: 1, style: 2)).line, "Mossad needs more calls with Sam for a read: 3 of 5")
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: nil, brief: nil).line, "Mossad needs more calls with Sam for a read: 0 of 5")
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: bar(6), brief: read(calls: 6, daysAgo: 1, style: 2)), .reading("The coach is reading your calls with Sam."))
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: bar(2), brief: new), .read(new), "a read that is there shows")
    }

    func testTheBarsOfEveryPersonForThePage() {
        var f = ReadFixture.samOverTheBar()
        f.usual("a", daysAgo: 2, with: "Ana Ruiz")
        let bars = PersonReadBar.all(records: f.records, ledger: f.ledger, saved: f.saved, owner: ReadFixture.owner)
        XCTAssertEqual(bars[f.samID]?.calls, 6)
        XCTAssertEqual(bars[f.ana.id.rawValue]?.calls, 1)
        XCTAssertNil(bars[f.avery.id.rawValue])
    }
}
