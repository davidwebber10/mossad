import XCTest
@testable import MossadCore

/// The rules of several requests of the reads at the same time, apart from the requests themselves: how many may be
/// out, what an answer changes, and what a request that is out keeps of the cap.
final class PersonReadLaneTests: XCTestCase {
    // MARK: How many are out

    func testThreePeopleAreOutAtTheSameTimeAndNeverFour() {
        XCTAssertEqual(PersonReadRun.width, 3)
        var lane = PersonReadLane(width: PersonReadRun.width)
        for p in ["a", "b", "c"] {
            XCTAssertTrue(lane.mayStart)
            lane.start(p)
        }
        XCTAssertFalse(lane.mayStart, "a fourth waits for an answer")
        XCTAssertFalse(lane.land("b", .reply))
        XCTAssertTrue(lane.mayStart)
        XCTAssertEqual(lane.flying, ["a", "c"])
    }

    func testAModelOnThisMacAndAModelWithASmallContextGetOneRequestAtATime() {
        let large = ReadStubModel(writer: [:]), small = SmallReadStubModel(writer: [:])
        XCTAssertEqual(PersonReadRun.width(llm: large, service: .claude), 3)
        XCTAssertEqual(PersonReadRun.width(llm: large, service: .openrouter), 3)
        XCTAssertEqual(PersonReadRun.width(llm: large, service: .local), 1, "a server on this Mac answers one request at a time")
        XCTAssertEqual(PersonReadRun.width(llm: small, service: .claude), 1)
        XCTAssertEqual(PersonReadRun.width(llm: large, service: .claude, most: 1), 1)
        XCTAssertEqual(PersonReadRun.width(llm: large, service: .claude, most: 0), 1, "never none")
    }

    // MARK: Failures

    func testTwoFailuresWithNoSuccessBetweenThemEndTheRun() {
        var lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        lane.land("b", .failed)
        XCTAssertFalse(lane.ended)
        lane.land("a", .failed)
        XCTAssertTrue(lane.ended, "in the order of the answers, not of the starts")
        XCTAssertFalse(lane.mayStart, "no new request starts")
        // The one that is still out may end, and it is no failure.
        lane.land("c", .reply)
        XCTAssertTrue(lane.ended)
        XCTAssertFalse(lane.mayStart)
    }

    func testASuccessBetweenTwoFailuresKeepsTheRunGoing() {
        var lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        lane.land("a", .failed)
        lane.land("b", .reply)
        lane.land("c", .failed)
        XCTAssertFalse(lane.ended)
        XCTAssertEqual(lane.failures, 1)
        // A read that could not be saved is a failure after its reply.
        lane.start("d")
        lane.land("d", .reply)
        lane.fail()
        XCTAssertFalse(lane.ended)
        lane.start("e")
        lane.land("e", .failed)
        XCTAssertTrue(lane.ended)
    }

    func testACancelledRequestIsNoFailure() {
        var lane = PersonReadLane(width: 3)
        ["a", "b"].forEach { lane.start($0) }
        lane.land("a", .failed)
        XCTAssertFalse(lane.land("b", .cancelled))
        XCTAssertEqual(lane.failures, 1)
        XCTAssertFalse(lane.ended)
    }

    // MARK: Too many requests

    func testTooManyRequestsIsNoFailureAndTheRunGoesOnOneAtATime() {
        var lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        lane.land("b", .failed)
        XCTAssertTrue(lane.land("a", .busy), "tried again in this run")
        XCTAssertEqual(lane.failures, 1, "no failure, and no failure in a row")
        XCTAssertFalse(lane.ended)
        XCTAssertEqual(lane.width, 1)
        XCTAssertFalse(lane.mayStart, "one is still out")
        XCTAssertNil(lane.nextAgain, "after the others that are out ended")
        lane.land("c", .reply)
        XCTAssertTrue(lane.mayStart)
        XCTAssertEqual(lane.nextAgain, "a", "before the next person")
        lane.start("a")
        XCTAssertNil(lane.nextAgain)
        XCTAssertFalse(lane.mayStart, "one at a time for the rest of the run")
        lane.land("a", .reply)
        lane.start("d")
        XCTAssertFalse(lane.mayStart)
        XCTAssertEqual(lane.width, 1)
    }

    func testASecondTooManyRequestsAfterAReplyLeavesThePersonForTheNextRun() {
        var lane = PersonReadLane(width: 3)
        ["a", "b"].forEach { lane.start($0) }
        XCTAssertTrue(lane.land("a", .busy))
        lane.land("b", .reply)
        lane.start("a")
        XCTAssertFalse(lane.land("a", .busy), "once in a run")
        XCTAssertNil(lane.nextAgain)
        XCTAssertEqual(lane.failures, 0)
        XCTAssertFalse(lane.ended, "a reply came between the two")
        XCTAssertTrue(lane.mayStart, "the run goes on with the next person")
    }

    func testTwoTooManyRequestsWithNoReplyBetweenThemEndTheRunWithNoFailure() {
        // One at a time: the person's one more try was not taken either.
        var lane = PersonReadLane(width: 1)
        lane.start("a")
        XCTAssertTrue(lane.land("a", .busy))
        XCTAssertNil(lane.end)
        lane.start("a")
        XCTAssertFalse(lane.land("a", .busy))
        XCTAssertEqual(lane.end, .busy)
        XCTAssertTrue(lane.ended)
        XCTAssertFalse(lane.mayStart, "no new request starts")
        XCTAssertEqual(lane.failures, 0, "no failure of anybody")

        // Three out: the second answer of the kind ends the run, before anybody is tried again.
        lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        lane.land("a", .busy)
        lane.land("b", .busy)
        XCTAssertEqual(lane.end, .busy)
        lane.land("c", .reply)
        XCTAssertEqual(lane.end, .busy, "a reply of one that was out does not start the run again")
        XCTAssertNil(lane.nextAgain, "nobody is tried again in a run that ended")
        XCTAssertFalse(lane.mayStart)
    }

    func testOnlyAReplyBetweenThemKeepsTheRunGoingAfterTooManyRequests() {
        var lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        lane.land("a", .busy)
        lane.land("b", .failed)
        XCTAssertNil(lane.end)
        lane.land("c", .busy)
        XCTAssertEqual(lane.end, .busy, "a failure between them is no reply")
        XCTAssertEqual(lane.failures, 1)

        lane = PersonReadLane(width: 3)
        ["a", "b"].forEach { lane.start($0) }
        lane.land("a", .failed)
        lane.land("b", .failed)
        XCTAssertEqual(lane.end, .failures)
    }

    func testAPersonWhoWaitsForTheSecondTryIsNotTriedAfterTheRunEnded() {
        var lane = PersonReadLane(width: 3)
        ["a", "b", "c"].forEach { lane.start($0) }
        XCTAssertTrue(lane.land("a", .busy))
        lane.land("b", .failed)
        lane.land("c", .failed)
        XCTAssertTrue(lane.ended)
        XCTAssertFalse(lane.mayStart)
    }

    func testTheProvidersTooManyRequestsAndOverloadedAreToldApartFromAFailure() {
        XCTAssertTrue(PersonReadWriter.isBusy(SummaryError.http(429, "rate_limit_error")))
        XCTAssertTrue(PersonReadWriter.isBusy(SummaryError.http(529, "Overloaded")))
        XCTAssertTrue(PersonReadWriter.isBusy(ProviderError.http("OpenRouter", 429, "")))
        XCTAssertTrue(PersonReadWriter.isBusy(ProviderError.http("OpenAI", 529, "")))
        XCTAssertFalse(PersonReadWriter.isBusy(SummaryError.http(500, "")))
        XCTAssertFalse(PersonReadWriter.isBusy(SummaryError.http(400, "prompt is too long")))
        XCTAssertFalse(PersonReadWriter.isBusy(SummaryError.cutOff))
        XCTAssertFalse(PersonReadWriter.isBusy(ProviderError.failed("OpenAI", "cut off")))
        XCTAssertFalse(PersonReadWriter.isBusy(URLError(.timedOut)))
    }

    // MARK: The cap, with requests that are out

    /// The dollars of a run, as the usage log would have them.
    private final class Spend: @unchecked Sendable {
        private let lock = NSLock()
        private var dollars = 0.0
        var now: Double { lock.withLock { dollars } }
        func add(_ d: Double) { lock.withLock { dollars += d } }
    }

    func testARequestOfTheFirstRoundStartsOnlyWhenItFitsWithTheWorstOfTheOnesThatAreOut() async {
        // Each request: $1.00 for the test before it, $2.00 at its worst. The yes has $4.50 left.
        let spend = Spend()
        let flight = PersonReadFlight(dollars: 4.5, spent: { spend.now })
        var a = await flight.startFirst("a", full: 1, worst: 2) != nil
        XCTAssertTrue(a)
        let b = await flight.startFirst("b", full: 1, worst: 2) != nil
        XCTAssertTrue(b, "$2.00 and $1.00")
        var c = await flight.startFirst("c", full: 1, worst: 2) != nil
        XCTAssertFalse(c, "$4.00 of the two that are out and $1.00: each fits alone, the three do not")
        var out = await flight.out
        XCTAssertEqual(out, 2, "a request that did not start keeps nothing")
        // An answer came, and it cost $0.80.
        spend.add(0.8)
        await flight.land("a")
        let at = await flight.startFirst("c", full: 1, worst: 2)
        c = at != nil
        XCTAssertTrue(c, "$0.80 spent, $2.00 out, and $1.00")
        XCTAssertEqual(at, 0.8, "a start answers the dollars of the run then, read one time")
        spend.add(1.6)
        await flight.land("b")
        await flight.land("c")
        out = await flight.out
        XCTAssertEqual(out, 0)
        // With nobody out, the test is the one of before: what is spent and the request.
        spend.add(1.0)
        a = await flight.startFirst("a", full: 1, worst: 2) != nil
        XCTAssertTrue(a, "$3.40 and $1.00")
        await flight.land("a")
        spend.add(0.2)
        a = await flight.startFirst("a", full: 1, worst: 2) != nil
        XCTAssertFalse(a, "$3.60 and $1.00 are more than the $4.50")
    }

    func testTheRoomIsKeptInHundredthsOfACentAndAYesWithNoDollarsHasNoDollarLimit() async {
        let exact = PersonReadFlight(dollars: 3, spent: { 0 })
        let a = await exact.startFirst("a", full: 1, worst: 2) != nil
        let b = await exact.startFirst("b", full: 1.000_05, worst: 2) != nil
        XCTAssertTrue(a && b, "a request that fits exactly still fits")
        let open = PersonReadFlight(dollars: nil, spent: { 1_000 })
        for p in ["a", "b", "c"] {
            let ok = await open.startFirst(p, full: 50, worst: 90) != nil
            XCTAssertTrue(ok)
        }
    }

    func testTheSecondTryAfterACutOffReplyCountsTheOthersThatAreOut() async {
        let spend = Spend()
        let flight = PersonReadFlight(dollars: 6.5, spent: { spend.now })
        for p in ["a", "b"] {
            let ok = await flight.startFirst(p, full: 1, worst: 2) != nil
            XCTAssertTrue(ok)
        }
        // The reply of "a" was cut off at the limit: $2.00 are spent. One more request of "a" needs $1.00 beside
        // the $2.00 that "b" may still cost.
        spend.add(2)
        var again = await flight.secondTry("a", full: 1, first: true)
        XCTAssertTrue(again, "$2.00 spent, $2.00 out, and $1.00")
        spend.add(1.6)
        again = await flight.secondTry("a", full: 1, first: true)
        XCTAssertFalse(again, "$3.60 spent, $2.00 out, and $1.00 pass the $6.50")
        await flight.land("b")
        again = await flight.secondTry("a", full: 1, first: true)
        XCTAssertTrue(again, "alone it is the test of before: what is spent and one more request")
    }

    func testTheRewritesCountTheOnesThatAreOutAgainstTheirOwnRoom() async {
        typealias Room = PersonReadBacklog.Room
        // The run spent $5.00 before the rewrites (the first round): that is not theirs.
        let spend = Spend()
        spend.add(5)
        let flight = PersonReadFlight(dollars: nil, spent: { spend.now })
        var a = await flight.startRewrite("a", cost: 0.5, worst: 1.5, room: .dollars(2.2)) != nil
        XCTAssertTrue(a)
        var b = await flight.startRewrite("b", cost: 0.5, worst: 1.5, room: .dollars(2.2)) != nil
        XCTAssertTrue(b, "$1.50 out and $0.50")
        let c = await flight.startRewrite("c", cost: 0.5, worst: 1.5, room: .dollars(2.2)) != nil
        XCTAssertFalse(c, "$3.00 out and $0.50")
        // "a" was cut off after $1.50: its second try needs a full request beside what "b" may cost.
        spend.add(1.5)
        var again = await flight.secondTry("a", full: 0.8, first: false)
        XCTAssertFalse(again, "$1.50 spent, $1.50 out, and $0.80 pass the $2.20")
        await flight.land("b")
        again = await flight.secondTry("a", full: 0.6, first: false)
        XCTAssertTrue(again, "$1.50 and $0.60")
        await flight.land("a")
        // With nobody out, the room is the ledger's of now, and the dollars count from now.
        a = await flight.startRewrite("a", cost: 0.5, worst: 1.5, room: .dollars(0.6)) != nil
        XCTAssertTrue(a)
        await flight.land("a")
        a = await flight.startRewrite("a", cost: 0.5, worst: 1.5, room: .dollars(0.4)) != nil
        XCTAssertFalse(a)

        // A price that is not known: a count of people, and the ones that are out are people of it.
        let counted = PersonReadFlight(dollars: nil, spent: { 0 })
        a = await counted.startRewrite("a", cost: 0, worst: 0, room: .people(2)) != nil
        b = await counted.startRewrite("b", cost: 0, worst: 0, room: .people(2)) != nil
        let third = await counted.startRewrite("c", cost: 0, worst: 0, room: .people(2)) != nil
        XCTAssertEqual([a, b, third], [true, true, false])
        again = await counted.secondTry("a", full: 0, first: false)
        XCTAssertTrue(again, "the person is one of the count already")
        // One came back and is in the ledger now: the room of the ones that are still out does not grow.
        await counted.land("a")
        let fourth = await counted.startRewrite("c", cost: 0, worst: 0, room: .people(1)) != nil
        XCTAssertFalse(fourth, "2 of the 2 people went since nobody was out")
        // A model on this Mac has no limit.
        let free = PersonReadFlight(dollars: nil, spent: { 0 })
        for p in ["a", "b", "c"] {
            let ok = await free.startRewrite(p, cost: 9, worst: 9, room: .unlimited) != nil
            XCTAssertTrue(ok)
        }
    }

    func testTheWorstCostOfARequestIsAReplyOfTheWholeOutputLimit() {
        let price = PersonReadBacklog.price(service: .claude, model: "claude-fable-5-2").cost
        // Fable 5.2: $8 and $40 for a million tokens.
        XCTAssertEqual(PersonReadBacklog.worstCost(input: 100_000, price: price), 0.8 + 2.56, accuracy: 0.000_001)
        XCTAssertEqual(PersonReadWriter.outputLimit, 64_000)
        XCTAssertGreaterThan(PersonReadBacklog.worstCost(input: 100_000, price: price), PersonReadBacklog.capCost(input: 100_000, price: price))
    }
}
