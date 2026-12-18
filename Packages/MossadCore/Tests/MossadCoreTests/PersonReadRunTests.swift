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
        let pack = PersonReadPrompt.writerUser(f.evidence()!)
        XCTAssertGreaterThan(e.inputTokens, (PersonReadPrompt.writerSystem.count + pack.count) / 4, "the writer's request and the judge's")
        XCTAssertEqual(e.outputTokens, PersonReadBacklog.writerOutputTokens + PersonReadBacklog.judgeOutputTokens)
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

    private func run(_ model: ReadStubModel, live: Bool = false, spent: @escaping @Sendable (Date) -> Double = { _ in 0 }) async -> PersonReadRun.Outcome {
        let live = live
        return await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: { ReadFixture.now },
                                       spent: spent, isLive: { live })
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
        XCTAssertEqual(out.requests, 2)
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
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertEqual(out.tried, 0)
    }

    func testThreePeopleForARunNoRequestWhileACallRecordsAndWordsForAnybodyAreDropped() async throws {
        var f = ReadFixture.samOverTheBar()
        f.more = ["Kit Moss", "Rae Lind"].map { ReadFixture.person($0) }
        for (n, p) in [f.ana, f.lee, f.more[0], f.more[1]].enumerated() {
            for i in 0..<6 { f.keep(f.usual("o\(n)\(i)", daysAgo: Double(10 + i * 7), with: p.displayName, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: p) }
        }
        try write(f)
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model, live: true)
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertTrue(model.requests.isEmpty)
        out = await run(model)
        XCTAssertEqual(out.tried, 3)
        // The stub writes the same words for everybody. Two people may have them; for the third they are words for
        // anybody, so code drops them, the judge is not asked, and nothing is saved.
        XCTAssertEqual(out.written, 2)
        XCTAssertEqual(model.requests.count, 5)
        XCTAssertFalse(PersonReadLedger.load(from: paths.coach).firstRoundDone, "two people still wait")
        out = await run(model)
        XCTAssertEqual(out.tried, 2)
        XCTAssertEqual(out.written, 0)
        XCTAssertEqual(model.requests.count, 7)
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(ledger.firstRoundDone)
        XCTAssertEqual(ledger.people.values.filter { $0.result == .written }.count, 2)
        XCTAssertEqual(ledger.people.values.filter { $0.result == .tooFew }.count, 3)
        XCTAssertEqual(CoachProfile.peek(in: paths.coach).people.values.filter { $0.brief?.style == 3 }.count, 2)
    }

    func testADraftWithTooFewSectionsSavesNothingAndWaitsForThreeMoreCalls() async throws {
        try write(ReadFixture.samOverTheBar())
        PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: "claude-sonnet-4-5", service: .claude, now: now)
        var draft = PersonReadWriterTests.draft()
        draft["engages"] = []
        draft["to_engage"] = []
        let model = ReadStubModel(writer: draft)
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
        XCTAssertEqual(out.stopped, "an error")
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.values.first?.result, .failed)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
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
        let q = try XCTUnwrap(profile.questions.last)
        XCTAssertEqual(q.status, .rejected)
        XCTAssertEqual(q.statement, "A short yes from Sam means Sam is listening.")
        XCTAssertEqual(q.person, f.samID)
        // The next pack names it, and code drops it if the writer brings it back.
        let e = try XCTUnwrap(f.evidence(profile: profile))
        XCTAssertEqual(e.notTrue, ["A short yes from P1 means P1 is listening."])
        let back = PersonReadDraft.Point(id: "T1", section: .thinks, text: "A short yes from P1 means that P1 is listening.", cites: ["M1", "M2", "M3"])
        XCTAssertEqual(PersonReadRules.check(back, in: PersonReadDraft(points: [back]), evidence: e, table: e.table)?.reason, .notRight)
        XCTAssertFalse(profile.notRight(point: id, of: "Sam Carter", people: f.saved, now: now), "it is gone")
        XCTAssertEqual(profile.questions.count, 1)
        XCTAssertFalse(profile.notRight(point: "r0000000000", of: "Lee Park", people: f.saved, now: now))
    }

    func testNotRightOnTheHeadlinePutsTheNextInsightInItsPlace() throws {
        var (profile, brief, f) = profileWithRead()
        XCTAssertTrue(profile.notRight(point: PersonBrief.Point.id(of: brief.headline), of: "Sam Carter", people: f.saved, now: now))
        let after = try XCTUnwrap(profile.people["Sam Carter"]?.brief)
        XCTAssertEqual(after.headline, "A short yes from Sam means Sam is listening.")
        XCTAssertEqual(after.sections[0].points.map(\.text), ["Sam asks who has done it before."])
        XCTAssertEqual(after.sections[1].points[0].restsOn, PersonBrief.Point.id(of: after.headline), "the advice still names its insight")
        XCTAssertEqual(profile.questions.last?.statement, "Sam decides after the earlier case.")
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
