import XCTest
@testable import MossadCore

/// The money of the reads: the cap of the yes holds, a price that is not known is said so, and a person whose
/// request fails neither ends the first round early nor is asked for ever.
final class PersonReadMoneyTests: XCTestCase {
    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let fable = "claude-fable-5-2"
    private let sonnet = "claude-sonnet-4-5"

    override func setUpWithError() throws {
        root = tempDirectory()
        try ReadFixture.samOverTheBar().write(to: paths)
    }

    private func run(_ model: ReadStubModel, name: String? = nil, service: UsageEvent.Service = .claude, at time: Date? = nil,
                     spent: @escaping @Sendable (Date) -> Double = { _ in 0 }) async -> PersonReadRun.Outcome {
        let time = time ?? now
        return await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: name ?? fable, service: service, now: { time }, spent: spent, isLive: { false })
    }

    private func state(_ name: String? = nil, service: UsageEvent.Service = .claude, at time: Date? = nil)
        -> (estimate: PersonReadBacklog.Estimate, decision: PersonReadBacklog.Decision, progress: PersonReadBacklog.Progress?) {
        PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: name ?? fable, service: service, now: time ?? now)
    }

    private func approve(cap: Double, model: String? = nil) {
        var ledger = PersonReadLedger.load(from: paths.coach)
        ledger.approval = PersonReadLedger.Approval(date: now, model: model ?? fable, cap: cap, people: nil)
        ledger.save(to: paths.coach)
    }

    /// Sam and `more` other people, each over the bar.
    private func crowd(_ more: Int) throws {
        var f = ReadFixture.samOverTheBar()
        f.more = ["Kit Moss", "Rae Lind", "Jo Frey", "Max Hale"].prefix(more).map { ReadFixture.person($0) }
        for (n, p) in f.more.enumerated() {
            for i in 0..<6 { f.keep(f.usual("o\(n)x\(i)", daysAgo: Double(10 + i * 7), with: p.displayName, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: p) }
        }
        try f.write(to: paths)
    }

    // MARK: B6. The cap of the yes holds

    func testTheCapTestPricesTwiceTheReplyOfTheShownEstimate() {
        XCTAssertEqual(PersonReadBacklog.outputTokens, 16_000, "the estimate that the row shows")
        XCTAssertEqual(PersonReadBacklog.capOutputTokens, 32_000, "the test before a person's request")
        let e = state().estimate
        XCTAssertEqual(e.outputTokens, 16_000)
        // Fable 5.2: $8 and $40 for a million tokens.
        XCTAssertEqual(e.dollars, Double(e.inputTokens) * 8 / 1_000_000 + 0.64, accuracy: 0.000_001)
        XCTAssertEqual(e.headroom, 0.64, accuracy: 0.000_001, "16,000 more output tokens for the person with the largest request")
    }

    func testAPersonIsNotAskedWhenAReplyOfThirtyTwoThousandTokensDoesNotFitInTheCap() async throws {
        let e = state().estimate
        let full = e.dollars + 0.64
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        // The estimate fits; a reply of twice its length does not.
        approve(cap: full - 0.01)
        XCTAssertGreaterThan(full - 0.01, e.dollars)
        var out = await run(model)
        XCTAssertEqual(out.stopped, "the cap")
        XCTAssertTrue(model.requests.isEmpty, "nothing is sent past the cap of the yes")
        guard case .wait(.capReached(let people, _, _)) = out.decision else { return XCTFail("\(out.decision)") }
        XCTAssertEqual(people, 1)
        // The room is kept in cents of a cent, rounded down.
        approve(cap: full + 0.001)
        out = await run(model)
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.written, 1)
    }

    func testTheYesGivesRoomForTheCapTestOfItsOwnRound() async throws {
        XCTAssertEqual(PersonReadBacklog.yesGives(estimate: 1.12, headroom: 0.64), 1.76, accuracy: 0.000_001, "one person: the estimate and the headroom")
        XCTAssertEqual(PersonReadBacklog.yesGives(estimate: 10, headroom: 0.64), 12.5, accuracy: 0.000_001, "many people: the estimate and a quarter")
        XCTAssertEqual(PersonReadBacklog.yesGives(estimate: 0.02, headroom: 0.01), 0.25, "25 cents at least")
        XCTAssertEqual(PersonReadBacklog.yesGives(estimate: 3.2), 4.0, accuracy: 0.000_001)
        // The yes for one person on an expensive model is enough for that person's request.
        let e = state().estimate
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(e.offer.dollars), e.dollars + e.headroom)
        XCTAssertTrue(PeopleSteps.approveReads(shown: e.offer, paths: paths, owner: ReadFixture.owner, model: fable, service: .claude, facts: nil, now: now).saved)
        let out = await run(ReadStubModel(writer: PersonReadWriterTests.draft()))
        XCTAssertEqual([out.tried, out.written], [1, 1])
        XCTAssertNil(out.stopped)
    }

    /// A stub whose requests are in a usage log, and the dollars of that log.
    private func billed(input: Int, output: Int, model name: String) -> (model: ReadStubModel, spent: @Sendable (Date) -> Double) {
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        let usage = UsageLog(directory: tempDirectory())
        model.log = usage
        model.tokens = (input: input, output: output, model: name)
        return (model, { _ in usage.all().reduce(0) { $0 + Pricing.cost($1) } })
    }

    func testTheSecondTryAfterACutOffReplyIsSentOnlyWhenItFitsInTheCap() async throws {
        // A reply cut off at the limit: 200,000 tokens in and 64,000 out on Fable 5.2 are $1.60 and $2.56.
        var (model, spent) = billed(input: 200_000, output: 64_000, model: fable)
        model.cutOffAt = [1]
        let full = state().estimate.dollars + 0.64
        // Room for the first request, but not for what it cost and one more.
        approve(cap: 4.16 + full - 0.01)
        var out = await run(model, spent: spent)
        XCTAssertEqual(model.requests.count, 1, "no second try past the cap")
        XCTAssertEqual([out.tried, out.failed, out.written], [1, 1, 0])
        var ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.people.values.first?.result, .failed, "failed for now")
        XCTAssertEqual(ledger.spent, 4.16, accuracy: 0.000_1, "the request that was cut off is paid for and counted")

        // With room for both, the second try goes and is the read.
        try? FileManager.default.removeItem(at: paths.coach.appendingPathComponent(PersonReadLedger.fileName))
        (model, spent) = billed(input: 200_000, output: 64_000, model: fable)
        model.cutOffAt = [1]
        approve(cap: 4.16 + full + 0.001)
        out = await run(model, spent: spent)
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertEqual([out.tried, out.failed, out.written, out.requests], [1, 0, 1, 2])
        ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.people.values.first?.result, .written)
    }

    func testTheSecondTryOfARewriteMustFitInTheRoomOfTheRewrites() async throws {
        var f = ReadFixture.samOverTheBar()
        for i in 0..<3 { f.keep(f.usual("n\(i)", daysAgo: Double(i) + 0.5, title: "Hiring sync", subject: "later \(i)")) }
        try f.write(to: paths)
        var profile = CoachProfile()
        profile.setBrief(PersonBrief(headline: "H", sections: [], calls: 6, updated: now.addingTimeInterval(-20 * 86_400), style: 3), for: "Sam Carter", people: CoachPeople.read(paths: paths))
        try profile.save(to: paths.coach)
        var ledger = PersonReadLedger()
        ledger.firstRoundDone = true
        ledger.save(to: paths.coach)
        // Sonnet 4: 200,000 tokens in and 64,000 out are $0.60 and $0.96. The rewrites have $2 in 30 days.
        let (model, spent) = billed(input: 200_000, output: 64_000, model: sonnet)
        model.cutOffAt = [1]
        let out = await run(model, name: sonnet, spent: spent)
        XCTAssertEqual(model.requests.count, 1, "$1.56 and a request of about $0.49 are more than the $2.00 of the rewrites")
        XCTAssertEqual([out.tried, out.failed], [1, 1])
    }

    // MARK: B4. A Claude id with no price row

    func testAClaudeIdWithNoPriceRowHasNoKnownPrice() {
        XCTAssertTrue(Pricing.knowsPrice(service: .claude, model: fable))
        XCTAssertTrue(Pricing.knowsPrice(service: .claude, model: "claude-opus-5-5-20261015"), "a dated snapshot has its model's row")
        XCTAssertFalse(Pricing.knowsPrice(service: .claude, model: "claude-made-up-9"))
        XCTAssertFalse(Pricing.knowsPrice(service: .claude, model: ""))
        XCTAssertTrue(Pricing.knowsPrice(service: .openai, model: "gpt-5.5"))
        XCTAssertFalse(Pricing.knowsPrice(service: .openai, model: "gpt-made-up"))
        XCTAssertFalse(Pricing.knowsPrice(service: .openrouter, model: "some/new-model"))
        XCTAssertTrue(Pricing.knowsPrice(service: .local, model: "llama"), "no cost is a known price")

        XCTAssertTrue(PersonReadBacklog.price(service: .claude, model: fable).known)
        XCTAssertFalse(PersonReadBacklog.price(service: .claude, model: "claude-made-up-9").known)
        XCTAssertTrue(PersonaFill.price(service: .claude, model: fable).known)
        XCTAssertFalse(PersonaFill.price(service: .claude, model: "claude-made-up-9").known)
        XCTAssertFalse(PersonaFill.price(service: .openrouter, model: "some/new-model").known)
        XCTAssertTrue(PersonaFill.price(service: .local, model: "llama").known)
    }

    func testTheRowOfAClaudeIdWithNoPriceRowSaysThatThePriceIsNotKnown() {
        let s = state("claude-made-up-9")
        XCTAssertFalse(s.estimate.priceKnown)
        XCTAssertEqual(s.decision, .wait(.unknownPrice(people: 1, model: "claude-made-up-9")))
        XCTAssertNil(s.estimate.offer.dollars, "never the default model's price as if it were this model's")
        // The older calls too: no dollar cap for a price that is not known.
        let budget = PersonaBudget()
        XCTAssertEqual(budget.decide(backlog: 4, estimate: 0.4, priceKnown: PersonaFill.price(service: .claude, model: "claude-made-up-9").known, free: false,
                                     model: "claude-made-up-9", referencesReady: true, now: now),
                       .wait(.unknownPrice(calls: 4, model: "claude-made-up-9")))
    }

    // MARK: B8. A price that is not known

    func testTheRowOfAPriceThatIsNotKnownOffersTheYes() {
        let one = PersonReadBacklog.Wait.unknownPrice(people: 1, model: "m9")
        XCTAssertEqual(one.button(yesGives: nil), "Write it")
        XCTAssertEqual(one.detail, "The price of m9 is not known.")
        let more = PersonReadBacklog.Wait.unknownPrice(people: 3, model: "m9")
        XCTAssertEqual(more.title, "Reads for 3 people")
        XCTAssertEqual(more.button(yesGives: nil), "Write them")
        XCTAssertEqual(more.button(yesGives: 0.25), "Write them", "the button names no dollars: nobody knows them")
    }

    func testTheFirstRoundWithAPriceThatIsNotKnownStartsAfterTheYesAndIsLimitedByTheCountOfPeople() async throws {
        try crowd(3)
        let router = "some/new-model"
        let row = state(router, service: .openrouter)
        XCTAssertEqual(row.decision, .wait(.unknownPrice(people: 4, model: router)))
        XCTAssertEqual(row.estimate.offer, YesOffer(model: router, count: 4, dollars: nil, free: false))
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await run(model, name: router, service: .openrouter)
        XCTAssertTrue(model.requests.isEmpty, "nothing before the yes")

        XCTAssertTrue(PeopleSteps.approveReads(shown: row.estimate.offer, paths: paths, owner: ReadFixture.owner, model: router, service: .openrouter, facts: nil, now: now).saved)
        var ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertEqual(ledger.approval?.people, 4)
        XCTAssertNil(ledger.approval?.cap)
        // Two more people came over the bar after the yes: the round stops at the count that the owner agreed to.
        ledger.approval?.people = 2
        ledger.save(to: paths.coach)
        out = await run(model, name: router, service: .openrouter)
        XCTAssertEqual([out.tried, out.written], [2, 2])
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertEqual(out.decision, .wait(.unknownPrice(people: 2, model: router)), "the row asks again for the people left")
        XCTAssertEqual(out.offer, YesOffer(model: router, count: 2, dollars: nil, free: false))
        XCTAssertFalse(PersonReadLedger.load(from: paths.coach).firstRoundDone)

        XCTAssertTrue(PeopleSteps.approveReads(shown: try XCTUnwrap(out.offer), paths: paths, owner: ReadFixture.owner, model: router, service: .openrouter, facts: nil, now: now).saved)
        out = await run(model, name: router, service: .openrouter)
        XCTAssertEqual([out.tried, out.written], [2, 2])
        XCTAssertEqual(out.decision, .done)
        XCTAssertTrue(PersonReadLedger.load(from: paths.coach).firstRoundDone)
    }

    // MARK: B5. The first round and a person whose request failed

    func testTheFirstRoundIsNotDoneWhileAPersonWhoseRequestFailedHasNoRead() async throws {
        try crowd(2)
        approve(cap: 50)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.failsAt = [2]
        var out = await run(model)
        XCTAssertEqual([out.tried, out.written, out.failed], [3, 2, 1])
        XCTAssertNil(out.stopped)
        var ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertFalse(ledger.firstRoundDone, "one person has no read yet")
        XCTAssertEqual(out.decision, .wait(.retry(people: 1)))
        XCTAssertEqual(out.note, "1 person still waits for a read: a request failed. The coach tries again within a day.")
        XCTAssertNil(PersonReadBacklog.Wait.retry(people: 1).button(yesGives: out.offer?.dollars), "nothing to say yes to")

        // The row of Settings stays in the 20 hours, and nothing is sent.
        let row = state()
        XCTAssertEqual(row.decision, .wait(.retry(people: 1)))
        XCTAssertEqual(row.progress, PersonReadBacklog.Progress(done: 2, of: 3))
        out = await run(model)
        XCTAssertEqual(model.requests.count, 3)
        XCTAssertEqual(out.decision, .wait(.retry(people: 1)))
        XCTAssertFalse(PersonReadLedger.load(from: paths.coach).firstRoundDone)

        // After them the person is asked again inside the round, with its yes and its cap.
        let later = now.addingTimeInterval(20 * 3600)
        out = await run(model, at: later)
        XCTAssertEqual([out.tried, out.written], [1, 1])
        XCTAssertEqual(out.decision, .done)
        ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertTrue(ledger.firstRoundDone)
        XCTAssertEqual(ledger.firstPeople, 4, "the second try is a request of the round")
        XCTAssertEqual(ledger.rewrites, [], "and no rewrite")
    }

    func testTheRowOfAPersonWhoseRequestFailed() {
        typealias Wait = PersonReadBacklog.Wait
        XCTAssertEqual(Wait.retry(people: 1).title, "Read for 1 person")
        XCTAssertEqual(Wait.retry(people: 3).title, "Reads for 3 people")
        XCTAssertEqual(Wait.retry(people: 3).detail, "A request failed. The coach tries again within a day.")
        XCTAssertEqual(Wait.retry(people: 3).text, "3 people still wait for a read: a request failed. The coach tries again within a day.")
        XCTAssertNil(Wait.retry(people: 3).button(yesGives: 1.5))
        XCTAssertNil(Wait.retry(people: 3).button(yesGives: nil))
    }

    // MARK: B2. A person whose request fails

    func testAnEntryCountsItsFailuresAndAnOlderLedgerStillReads() throws {
        let old = #"{"people": {"p1": {"date": "2027-01-15T08:00:00Z", "calls": 6, "result": "failed"}}, "spent": 1.5}"#
        let ledger = try JSONDecoder.coach.decode(PersonReadLedger.self, from: Data(old.utf8))
        XCTAssertEqual(ledger.people["p1"]?.result, .failed)
        XCTAssertNil(ledger.people["p1"]?.failures)
        // With no count, the file is written as before.
        let plain = PersonReadLedger.Entry(date: now, calls: 6, result: .written)
        XCTAssertFalse(String(decoding: try JSONEncoder.coach.encode(plain), as: UTF8.self).contains("failures"))
        var failed = PersonReadLedger.Entry(date: now, calls: 6, result: .failed)
        failed.failures = 2
        XCTAssertEqual(try JSONDecoder.coach.decode(PersonReadLedger.Entry.self, from: JSONEncoder.coach.encode(failed)), failed)
        XCTAssertEqual(PersonReadBacklog.maxFailures, 3)
    }

    func testAfterThreeFailuresThePersonWaitsForThreeMoreCalls() {
        func bar(_ calls: Int) -> PersonReadBar { PersonReadBar(calls: calls, days: calls, talkSeconds: 4000) }
        func failed(_ count: Int?) -> PersonReadLedger.Entry {
            var e = PersonReadLedger.Entry(date: now.addingTimeInterval(-30 * 3600), calls: 6, result: .failed)
            e.failures = count
            return e
        }
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: failed(nil), now: now), .first, "an entry of before the count failed once")
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: failed(2), now: now), .first)
        XCTAssertNil(PersonReadBacklog.due(bar: bar(6), brief: nil, entry: failed(3), now: now), "not asked again each day for ever")
        XCTAssertNil(PersonReadBacklog.due(bar: bar(8), brief: nil, entry: failed(3), now: now))
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(9), brief: nil, entry: failed(3), now: now), .first, "3 more calls, as after a try that gave no read")
        XCTAssertEqual(PersonReadBacklog.due(bar: bar(9), brief: nil, entry: failed(4), now: now), .first)
    }

    func testThreeFailuresEndThePersonsPartOfTheRoundAndASuccessClearsTheCount() async throws {
        approve(cap: 50)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.fails = true
        var time = now
        for count in 1...3 {
            let out = await run(model, at: time)
            XCTAssertEqual(out.failed, 1, "try \(count)")
            let entry = try XCTUnwrap(PersonReadLedger.load(from: paths.coach).people.values.first)
            XCTAssertEqual(entry.result, .failed)
            XCTAssertEqual(entry.failures, count)
            XCTAssertEqual(PersonReadLedger.load(from: paths.coach).firstRoundDone, count == 3, "after 3 failures the person leaves the round")
            XCTAssertEqual(out.decision, count == 3 ? .done : .wait(.retry(people: 1)))
            time = time.addingTimeInterval(21 * 3600)
        }
        // A day later nothing is sent: the person waits for 3 more calls.
        let out = await run(model, at: time)
        XCTAssertEqual(out.tried, 0)
        XCTAssertEqual(model.requests.count, 3)
    }

    func testASuccessClearsTheCountOfFailures() async throws {
        approve(cap: 50)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.failsAt = [1, 2]
        _ = await run(model)
        _ = await run(model, at: now.addingTimeInterval(21 * 3600))
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.values.first?.failures, 2)
        let out = await run(model, at: now.addingTimeInterval(42 * 3600))
        XCTAssertEqual(out.written, 1)
        let entry = try XCTUnwrap(PersonReadLedger.load(from: paths.coach).people.values.first)
        XCTAssertEqual(entry.result, .written)
        XCTAssertNil(entry.failures)
    }
}
