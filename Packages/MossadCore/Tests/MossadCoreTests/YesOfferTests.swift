import XCTest
@testable import MossadCore

/// A yes button of Settings > Coach approves exactly what its row showed: the model and the amount.
final class YesOfferTests: XCTestCase {
    // MARK: A yes during a call

    func testAYesDuringACallWaitsForTheEndOfTheCall() {
        let offer = YesOffer(model: "claude-sonnet-4-5", count: 3, dollars: 1.2, free: false)
        var yes = YesAfterCall()
        XCTAssertFalse(yes.waits)
        // No call: the caller checks the yes now, and nothing is held.
        XCTAssertFalse(yes.click(offer, recording: false))
        XCTAssertFalse(yes.waits)
        XCTAssertNil(yes.due(recording: false))
        // A call records: the click is kept, and nothing is read or estimated until the call ends.
        XCTAssertTrue(yes.click(offer, recording: true))
        XCTAssertTrue(yes.waits)
        XCTAssertNil(yes.due(recording: true), "the call still records")
        XCTAssertTrue(yes.waits)
        XCTAssertEqual(yes.due(recording: false), offer, "the offer of the click, for the check of the yes")
        XCTAssertFalse(yes.waits)
        XCTAssertNil(yes.due(recording: false), "given once")
        XCTAssertEqual(YesAfterCall.words, "After this call.")
    }

    func testAYesThatWaitsGoesWithItsRow() {
        let offer = YesOffer(model: "claude-sonnet-4-5", count: 3, dollars: 1.2, free: false)
        var yes = YesAfterCall()
        yes.click(offer, recording: true)
        // The model changed during the call: the row is gone, and the yes was for its price.
        yes.drop()
        XCTAssertFalse(yes.waits)
        XCTAssertNil(yes.due(recording: false))
    }

    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let sonnet = "claude-sonnet-4-5"
    private let fable = "claude-fable-5-2"

    override func setUpWithError() throws {
        root = tempDirectory()
        try ReadFixture.samOverTheBar().write(to: paths)
    }

    private func offer(_ model: String = "m1", count: Int = 4, dollars: Double? = 4.0, free: Bool = false) -> YesOffer {
        YesOffer(model: model, count: count, dollars: dollars, free: free)
    }

    // MARK: The rule

    func testTheSameModelAndAmountApproves() {
        XCTAssertTrue(offer().approves(offer()))
        XCTAssertTrue(offer().approves(offer(count: 3, dollars: 3.2)), "less than the row showed is within the yes")
        XCTAssertTrue(offer(dollars: nil, free: true).approves(offer(dollars: nil, free: true)))
        XCTAssertTrue(offer(dollars: nil).approves(offer(dollars: nil)), "a price that is not known: the count is the amount")
    }

    func testAnotherModelRefuses() {
        XCTAssertFalse(offer().approves(offer("m2")))
        XCTAssertFalse(offer().approves(offer("m2", count: 1, dollars: 0.25)), "also a cheaper one: the row named its model")
    }

    func testAHigherEstimateOfNowRefuses() {
        XCTAssertFalse(offer().approves(offer(dollars: 4.01)))
        XCTAssertFalse(offer().approves(offer(count: 5)))
        XCTAssertFalse(offer(dollars: nil).approves(offer(count: 5, dollars: nil)))
    }

    func testAButtonWithDollarsIsNoYesToAPriceThatIsNotKnown() {
        XCTAssertFalse(offer().approves(offer(dollars: nil)))
        XCTAssertFalse(offer(dollars: nil).approves(offer()))
        XCTAssertFalse(offer(dollars: nil, free: true).approves(offer(dollars: nil)), "no cost is not an unknown price")
    }

    // MARK: The reads

    func testTheReadsEstimateGivesTheOfferOfItsRow() {
        let known = PersonReadBacklog.Estimate(people: 4, inputTokens: 1000, outputTokens: 100, dollars: 3.2, priceKnown: true, free: false, model: "m1")
        XCTAssertEqual(known.offer, offer(dollars: 4.0))
        var e = known
        e.priceKnown = false
        XCTAssertEqual(e.offer, offer(dollars: nil))
        e.free = true
        XCTAssertEqual(e.offer, offer(dollars: nil, free: true))
    }

    func testTheYesToTheReadsIsSavedOnlyForTheModelAndTheAmountOfTheRow() throws {
        let row = PersonReadBacklog.state(paths: paths, owner: ReadFixture.owner, model: sonnet, service: .claude, now: now)
        let shown = row.estimate.offer
        XCTAssertEqual(shown.model, sonnet)
        XCTAssertEqual(shown.count, 1)

        // The owner changed the People model after the row was drawn: the click approves nothing, and the answer is the row of now.
        var yes = PeopleSteps.approveReads(shown: shown, paths: paths, owner: ReadFixture.owner, model: fable, service: .claude, facts: nil, now: now)
        XCTAssertFalse(yes.saved)
        XCTAssertNil(PersonReadLedger.load(from: paths.coach).approval)
        guard case .wait(.needsYes(_, _, let model)) = yes.decision else { return XCTFail("\(yes.decision)") }
        XCTAssertEqual(model, fable)
        XCTAssertEqual(yes.offer.model, fable)
        XCTAssertGreaterThan(try XCTUnwrap(yes.offer.dollars), try XCTUnwrap(shown.dollars))

        // The same model, but the row showed less than the round costs now.
        var low = shown
        low.dollars = try XCTUnwrap(shown.dollars) - 0.05
        yes = PeopleSteps.approveReads(shown: low, paths: paths, owner: ReadFixture.owner, model: sonnet, service: .claude, facts: nil, now: now)
        XCTAssertFalse(yes.saved)
        XCTAssertNil(PersonReadLedger.load(from: paths.coach).approval)
        XCTAssertEqual(yes.offer, shown)

        // What the row showed is what is saved.
        yes = PeopleSteps.approveReads(shown: shown, paths: paths, owner: ReadFixture.owner, model: sonnet, service: .claude, facts: nil, now: now)
        XCTAssertTrue(yes.saved)
        let approval = try XCTUnwrap(PersonReadLedger.load(from: paths.coach).approval)
        XCTAssertEqual(approval.model, sonnet)
        XCTAssertEqual(approval.cap, shown.dollars)
        guard case .write = yes.decision else { return XCTFail("\(yes.decision)") }
    }

    // MARK: The older calls

    private func olderCalls() throws {
        // Sam's calls are older calls that the persona step has not read.
        var f = ReadFixture()
        for i in 0..<6 { f.usual("s\(i)", daysAgo: Double(10 + i * 7), read: false) }
        try f.write(to: paths)
    }

    func testTheYesToTheOlderCallsIsSavedOnlyForTheModelAndTheAmountOfTheRow() throws {
        try olderCalls()
        let dir = PersonaStore(paths: paths).directory
        func yes(_ shown: YesOffer, model: String, archetype: String? = nil) -> PersonaBacklog.Yes {
            PersonaBacklog.approve(shown: shown, paths: paths, owner: ReadFixture.owner, model: model, service: .claude, since: now,
                                   archetypePrice: archetype.map { PersonaFill.price(service: .claude, model: $0).cost }, now: now)
        }
        let row = yes(YesOffer(model: "nothing", count: 0, dollars: 0, free: false), model: sonnet)
        XCTAssertFalse(row.saved)
        XCTAssertNil(PersonaBudget.load(from: dir).approval)
        XCTAssertEqual(row.offer.model, sonnet)
        XCTAssertEqual(row.offer.count, 6)
        let shown = row.offer

        // Another model of the habit pass: no yes.
        XCTAssertFalse(yes(shown, model: fable).saved)
        XCTAssertNil(PersonaBudget.load(from: dir).approval)
        // What the row showed.
        let done = yes(shown, model: sonnet)
        XCTAssertTrue(done.saved)
        let approval = try XCTUnwrap(PersonaBudget.load(from: dir).approval)
        XCTAssertEqual(approval.model, sonnet)
        XCTAssertEqual(approval.cap, shown.dollars)
    }

    func testAnOlderCallsRowWithAPriceThatIsNotKnownNamesNoDollars() throws {
        try olderCalls()
        let row = PersonaBacklog.approve(shown: YesOffer(model: "nothing", count: 0, dollars: nil, free: false), paths: paths, owner: ReadFixture.owner,
                                         model: "some/new-model", service: .openrouter, since: now, now: now)
        XCTAssertFalse(row.saved)
        XCTAssertEqual(row.offer, YesOffer(model: "some/new-model", count: 6, dollars: nil, free: false))
        let done = PersonaBacklog.approve(shown: row.offer, paths: paths, owner: ReadFixture.owner, model: "some/new-model", service: .openrouter, since: now, now: now)
        XCTAssertTrue(done.saved)
        XCTAssertEqual(PersonaBudget.load(from: PersonaStore(paths: paths).directory).approval?.calls, 6)
    }
}

extension ReadFixture {
    /// The fixture on disk: the records, the people, the persona files, and the persona ledger.
    func write(to paths: Paths) throws {
        try paths.ensureDirectories()
        for r in records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(people)
        let store = PersonaStore(paths: paths)
        for p in personas.values { try store.save(p) }
        ledger.save(to: store.directory)
    }
}
