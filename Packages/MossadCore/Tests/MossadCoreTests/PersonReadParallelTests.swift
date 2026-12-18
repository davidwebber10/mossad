import XCTest
@testable import MossadCore

/// The run of the reads with the requests of up to 3 people out at the same time: the cap, the one writer, a call,
/// failures, a provider with no room, and how far the round is. The model is held and let go by person.
final class PersonReadParallelTests: XCTestCase {
    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let fable = "claude-fable-5-2"
    private var running: Task<PersonReadRun.Outcome, Never>?

    override func setUpWithError() throws {
        root = tempDirectory()
    }

    override func tearDown() {
        // A test that failed in the middle leaves no request held.
        running?.cancel()
    }

    // MARK: The world

    private static let others = ["Kit Moss", "Rae Lind", "Jo Frey", "Max Hale", "Ida Voss", "Ned Crane", "Uma Bell", "Cal Reyes", "Fay Hart", "Gus Lane", "Pia Dunn", "Ty Marsh"]

    /// Sam and `more` other people, each over the bar with 6 read calls. The yes has `cap` dollars.
    @discardableResult
    private func crowd(_ more: Int, cap: Double = 1_000, also: (inout ReadFixture) -> Void = { _ in }) throws -> ReadFixture {
        var f = ReadFixture.samOverTheBar()
        f.more = Self.others.prefix(more).map { ReadFixture.person($0) }
        for (n, p) in f.more.enumerated() {
            for i in 0..<6 { f.keep(f.usual("o\(n)x\(i)", daysAgo: Double(10 + i * 7), with: p.displayName, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: p) }
        }
        also(&f)
        try f.write(to: paths)
        approve(cap: cap)
        return f
    }

    private func approve(cap: Double) {
        var ledger = PersonReadLedger.load(from: paths.coach)
        ledger.approval = PersonReadLedger.Approval(date: now, model: fable, cap: cap, people: nil)
        ledger.save(to: paths.coach)
    }

    private func due() -> [PersonReadBacklog.Candidate] {
        PersonReadBacklog.due(context: .load(paths: paths, owner: ReadFixture.owner), profile: .peek(in: paths.coach), ledger: .load(from: paths.coach), now: now)
    }

    /// The first names of the people who are due, in the order of the run's starts.
    private func order() -> [String] { due().map { PersonNames.first($0.name) } }

    /// The id of each person who is due, by first name. Asked before a run: a person with an answer is not due.
    private func ids() -> [String: String] { Dictionary(uniqueKeysWithValues: due().map { (PersonNames.first($0.name), $0.person) }) }

    private func ledger() -> PersonReadLedger { PersonReadLedger.load(from: paths.coach) }

    /// The people who have a read of now, by first name.
    private func read() -> Set<String> {
        let saved = CoachPeople.read(paths: paths), memory = CoachProfile.peek(in: paths.coach)
        return Set((PeopleStore.peek(in: paths.people) ?? []).filter { memory.note(on: $0.displayName, people: saved)?.value.brief?.style == 3 }
            .map { PersonNames.first($0.displayName) })
    }

    /// What a run tells: its saves by first name, and how far the round is.
    private struct Seen {
        let saves = RunMarks<String>()
        let progress = RunMarks<PersonReadBacklog.Progress>()
        /// Each time the run asked for its dollars so far. It asks when an answer arrives, before it decides.
        let asks = RunMarks<Int>()
        /// Each answer that the run is done with: a step of the round.
        func landed(_ n: Int) -> XCTestExpectation { progress.count(n + 1) }
        /// The next answer arrived at the run, also one that is no step of the round. Asked before the answer is
        /// let go, while the run waits for its requests.
        func nextAnswer() -> XCTestExpectation { asks.count(asks.values.count + 1) }
    }

    private func start(_ model: any LanguageModel, seen: Seen = Seen(), service: UsageEvent.Service = .claude, width: Int? = nil,
                       spent: @escaping @Sendable (Date) -> Double = { _ in 0 }, isLive: @escaping @Sendable () async -> Bool = { false },
                       isOn: @escaping @Sendable () async -> Bool = { true }) {
        let time = now, paths = paths, name = fable
        running = Task {
            await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: name, service: service, width: width ?? PersonReadRun.width,
                                    now: { time }, spent: { seen.asks.add(0); return spent($0) }, isLive: isLive, isOn: isOn,
                                    progress: { seen.progress.add($0) },
                                    save: { name, brief in
                                        // As the app does: one writer of the coach's memory.
                                        var memory = try CoachProfile.load(from: paths.coach)
                                        memory.setBrief(brief, for: name, people: CoachPeople.read(paths: paths))
                                        try memory.save(to: paths.coach)
                                        seen.saves.add(PersonNames.first(name))
                                    })
        }
    }

    private func end() async -> PersonReadRun.Outcome { await running!.value }

    private struct NeverHappened: Error {}

    /// Waits for what the run or the model tells. When it does not happen, the run is ended, so no request stays
    /// held, and the test ends there.
    private func wait(_ e: XCTestExpectation, file: StaticString = #filePath, line: UInt = #line) async throws {
        guard await XCTWaiter.fulfillment(of: [e], timeout: 10) != .completed else { return }
        XCTFail("did not happen: \(e.expectationDescription)", file: file, line: line)
        running?.cancel()
        throw NeverHappened()
    }

    /// What the test before a request asks for, and the most the request can cost, for each person who is due.
    private func costs() -> [(full: Double, worst: Double)] {
        let context = PersonReadEvidence.Context.load(paths: paths, owner: ReadFixture.owner), price = PersonReadBacklog.price(service: .claude, model: fable).cost
        return due().map { c in
            let t = PersonReadBacklog.tokens(PersonReadEvidence.build(person: c.person, context: context, profile: CoachProfile())!)
            return (PersonReadBacklog.capCost(input: t.input, price: price), PersonReadBacklog.worstCost(input: t.input, price: price))
        }
    }

    // MARK: Three at once

    func testThreeRequestsAreOutAtOnceAndNeverFour() async throws {
        try crowd(4)
        let people = order(), model = HeldReadModel(), seen = Seen()
        XCTAssertEqual(people.count, 5)
        start(model, seen: seen)
        try await wait(model.arrived(3))
        XCTAssertEqual(Set(model.asked), Set(people.prefix(3)), "the order of the starts is the order of the people")
        XCTAssertEqual(model.flying.count, 3)
        // An answer makes room for the next person, and only for one.
        model.release(people[1])
        try await wait(model.arrived(4))
        XCTAssertEqual(model.asked[3], people[3])
        model.release(people[0])
        try await wait(model.arrived(5))
        XCTAssertEqual(model.asked[4], people[4])
        for p in [people[2], people[3], people[4]] { model.release(p) }
        let out = await end()
        XCTAssertEqual(model.most, 3, "never 4")
        XCTAssertEqual([out.tried, out.written, out.requests, out.failed], [5, 5, 5, 0])
        XCTAssertNil(out.stopped)
        XCTAssertEqual(read().count, 5)
    }

    func testTheFirstRoundAtThreeAtOnceIsDoneWhenEveryPersonHasAReadAndTheCountNeverGoesBack() async throws {
        try crowd(12)
        let model = HeldReadModel(answers: .good), seen = Seen()
        start(model, seen: seen)
        let out = await end()
        XCTAssertEqual([out.tried, out.written, out.requests], [13, 13, 13])
        XCTAssertEqual(model.asked.count, 13, "one request for each person")
        XCTAssertLessThanOrEqual(model.most, 3)
        XCTAssertEqual(seen.progress.values.map(\.done), Array(0...13), "one step for each person, in the order of the answers")
        XCTAssertEqual(Set(seen.progress.values.map(\.of)), [13])
        XCTAssertEqual(out.progress, PersonReadBacklog.Progress(done: 13, of: 13))
        XCTAssertEqual(out.decision, .done)
        XCTAssertTrue(ledger().firstRoundDone)
        XCTAssertEqual(ledger().firstPeople, 13)
        XCTAssertEqual(ledger().people.values.filter { $0.result == .written }.count, 13)
        XCTAssertEqual(read().count, 13)
        XCTAssertEqual(seen.saves.values.count, 13)
    }

    // MARK: The cap

    func testARequestThatFitsAloneDoesNotStartWhileItPassesTheCapWithTheOnesThatAreOut() async throws {
        try crowd(2)
        let people = order(), c = costs()
        // Room for the worst of one request and the test of the next: two are out, and a third waits.
        let cap = max(c[0].worst, c[1].worst) + max(c[1].full, c[2].full) + 0.001
        XCTAssertLessThan(c[2].full, cap, "the third fits alone")
        XCTAssertGreaterThan(c[0].worst + c[1].worst + c[2].full, cap, "and not beside the worst of the two that are out")
        approve(cap: cap)
        let model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(2))
        XCTAssertEqual(Set(model.asked), Set(people.prefix(2)))
        // The first answer came and the log has no dollars of it: the third fits beside the one that is out.
        model.release(people[0])
        try await wait(model.arrived(3))
        XCTAssertEqual(model.asked[2], people[2])
        model.release(people[1])
        model.release(people[2])
        let out = await end()
        XCTAssertEqual(model.most, 2, "never three that pass the cap together")
        XCTAssertNil(out.stopped, "a request that waits for the ones that are out is not the cap")
        XCTAssertEqual([out.tried, out.written], [3, 3])
        XCTAssertTrue(ledger().firstRoundDone)
    }

    func testThePackOfAPersonWhoWaitsAtTheCapIsNotMadeAgainWhileNothingChanged() throws {
        try crowd(1)
        let context = PersonReadEvidence.Context.load(paths: paths, owner: ReadFixture.owner), who = due()
        let pack = try XCTUnwrap(PersonReadEvidence.build(person: who[0].person, context: context, profile: CoachProfile()))
        var held = PersonReadRun.Held(), made = 0
        let make = { () -> PersonReadEvidence? in made += 1; return pack }
        XCTAssertEqual(held.pack(of: "a", gone: [], memory: CoachProfile(), make: make), pack)
        XCTAssertEqual(held.pack(of: "a", gone: [], memory: CoachProfile(), make: make), pack)
        XCTAssertEqual(made, 1, "the same person, the same meetings, the same memory: the pack of before")
        // A meeting left, the owner said something, or it is another person: the pack is made from what is here now.
        _ = held.pack(of: "a", gone: ["c1"], memory: CoachProfile(), make: make)
        XCTAssertEqual(made, 2)
        var memory = CoachProfile()
        memory.summary = "The owner said something since."
        _ = held.pack(of: "a", gone: ["c1"], memory: memory, make: make)
        XCTAssertEqual(made, 3)
        _ = held.pack(of: "b", gone: ["c1"], memory: memory, make: make)
        XCTAssertEqual(made, 4)
        held.clear()
        _ = held.pack(of: "b", gone: ["c1"], memory: memory, make: make)
        XCTAssertEqual(made, 5, "a request that started keeps no pack")
        // A person with no pack keeps none.
        XCTAssertNil(held.pack(of: "c", gone: [], memory: memory, make: { nil }))
        _ = held.pack(of: "b", gone: ["c1"], memory: memory, make: make)
        XCTAssertEqual(made, 6)
    }

    func testAMeetingThatLeftWhileAPersonWaitedAtTheCapIsNotSent() async throws {
        // One more meeting for each person, so the test knows the meeting of whoever waits.
        let zebra = ["Sam": "zebra-s", "Kit": "zebra-k", "Rae": "zebra-r"]
        try crowd(2) { f in
            f.keep(f.usual("zebra-s", daysAgo: 3, subject: "the zebra carrier"))
            for p in f.more {
                let id = PersonNames.first(p.displayName) == "Kit" ? "zebra-k" : "zebra-r"
                f.keep(f.usual(id, daysAgo: 3, with: p.displayName, subject: "the zebra carrier"), of: p)
            }
        }
        let people = order(), c = costs()
        let cap = max(c[0].worst, c[1].worst) + max(c[1].full, c[2].full) + 0.001
        approve(cap: cap)
        let model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(2))
        XCTAssertTrue(model.pack(people[0]).contains("zebra"), "a meeting that is here is sent")
        // The third person waits for an answer, and one of that person's meetings is deleted meanwhile.
        try FileManager.default.removeItem(at: paths.callDirectory(try XCTUnwrap(zebra[people[2]])))
        model.release(people[0])
        try await wait(model.arrived(3))
        XCTAssertEqual(model.asked[2], people[2])
        XCTAssertFalse(model.pack(people[2]).contains("zebra"), "the pack is of the meetings that are here at the start of the request")
        model.release(people[1])
        model.release(people[2])
        let out = await end()
        XCTAssertEqual([out.tried, out.written, out.notSaved], [3, 3, 0])
    }

    func testTheRunStopsAtTheCapOnlyWithWhatIsSpentAndNobodyOut() async throws {
        try crowd(2)
        let people = order(), c = costs()
        let cap = max(c[0].worst, c[1].worst) + max(c[1].full, c[2].full) + 0.001
        approve(cap: cap)
        // Each reply costs as much as the worst of a request.
        let model = HeldReadModel(), dollars = HeldReadModel.Dollars()
        model.dollars = dollars
        model.price = c[0].worst
        start(model, spent: { _ in dollars.now })
        try await wait(model.arrived(2))
        model.release(people[0])
        model.release(people[1])
        let out = await end()
        XCTAssertEqual(model.asked.count, 2, "the third does not fit in what is left")
        XCTAssertEqual(out.stopped, "the cap")
        XCTAssertEqual([out.tried, out.written], [2, 2])
        XCTAssertEqual(ledger().spent, 2 * c[0].worst, accuracy: 0.000_1, "the dollars of both requests, each counted once")
        guard case .wait(.capReached(let left, _, _)) = out.decision else { return XCTFail("\(out.decision)") }
        XCTAssertEqual(left, 1)
        XCTAssertFalse(ledger().firstRoundDone)
    }

    func testTheSecondTryAfterACutOffReplyMustFitBesideTheOnesThatAreOut() async throws {
        try crowd(1)
        let people = order(), c = costs(), who = ids()
        // Room for both, and a dollar more: not for the $2.00 of a reply that was cut off and one more request.
        let cap = c[0].worst + c[1].full + 1
        approve(cap: cap)
        let model = HeldReadModel(), dollars = HeldReadModel.Dollars(), seen = Seen()
        model.dollars = dollars
        model.price = 2
        start(model, seen: seen, spent: { _ in dollars.now })
        try await wait(model.arrived(2))
        model.release(people[0], .cutOff)
        try await wait(seen.landed(1))
        XCTAssertEqual(model.asked.count, 2, "no second try while it passes the cap with the request that is out")
        model.release(people[1])
        let out = await end()
        XCTAssertEqual([out.tried, out.failed, out.written], [2, 1, 1])
        XCTAssertEqual(ledger().people[who[people[0]] ?? ""]?.result, .failed, "failed for now")
        XCTAssertEqual(ledger().spent, 4, accuracy: 0.000_1, "the reply that was cut off is paid for and counted")
    }

    func testAReadOutsideTheFirstRoundWaitsForTheRequestsOfTheFirstRound() async throws {
        // Sam and Kit have a read and 3 more calls; Rae and Jo wait for their first.
        var f = ReadFixture.samOverTheBar()
        f.more = Self.others.prefix(3).map { ReadFixture.person($0) }
        for (n, p) in f.more.enumerated() {
            for i in 0..<6 { f.keep(f.usual("o\(n)x\(i)", daysAgo: Double(10 + i * 7), with: p.displayName, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: p) }
        }
        for i in 0..<3 {
            f.keep(f.usual("n\(i)", daysAgo: Double(i) + 0.5, title: "Hiring sync", subject: "later \(i)"))
            f.keep(f.usual("k\(i)", daysAgo: Double(i) + 0.5, with: "Kit Moss", title: "Hiring sync", subject: "later \(i)"), of: f.more[0])
        }
        try f.write(to: paths)
        approve(cap: 1_000)
        var memory = CoachProfile()
        for name in ["Sam Carter", "Kit Moss"] {
            memory.setBrief(PersonBrief(headline: "H", sections: [], calls: 6, updated: now.addingTimeInterval(-20 * 86_400), style: 3), for: name, people: CoachPeople.read(paths: paths))
        }
        try memory.save(to: paths.coach)
        XCTAssertEqual(due().map(\.due), [.first, .first, .again, .again])
        let people = order(), model = HeldReadModel(), dollars = HeldReadModel.Dollars(), seen = Seen()
        model.dollars = dollars
        start(model, seen: seen, spent: { _ in dollars.now })
        try await wait(model.arrived(2))
        model.release(people[0])
        try await wait(seen.landed(1))
        model.release(people[1])
        try await wait(model.arrived(4))
        XCTAssertEqual(Set(model.asked.suffix(2)), Set(people.suffix(2)))
        model.release(people[2])
        model.release(people[3])
        let out = await end()
        XCTAssertEqual(model.most, 2, "the two kinds are never out together: each one's dollars go to its own cap")
        XCTAssertEqual([out.tried, out.written], [4, 4])
        let l = ledger()
        XCTAssertEqual(l.spent, 2, accuracy: 0.000_1, "the first round's dollars")
        XCTAssertEqual(l.rewrites.count, 2)
        XCTAssertEqual(l.rewrites.reduce(0) { $0 + $1.dollars }, 2, accuracy: 0.000_1, "and the rewrites' dollars")
        XCTAssertEqual(l.firstPeople, 2)
    }

    // MARK: One writer

    func testTheSavesHappenOneAtATimeInTheOrderOfTheAnswers() async throws {
        try crowd(2)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        model.release(people[2])
        try await wait(seen.landed(1))
        XCTAssertEqual(read(), [people[2]], "the first answer is saved while the two others are out")
        XCTAssertEqual(ledger().people.count, 1)
        XCTAssertEqual(model.flying.count, 2)
        model.release(people[0])
        try await wait(seen.landed(2))
        model.release(people[1])
        let out = await end()
        XCTAssertEqual(seen.saves.values, [people[2], people[0], people[1]], "the order of the answers, not of the starts")
        XCTAssertEqual(out.written, 3)
        let l = ledger()
        XCTAssertEqual(l.people.values.map(\.result), [.written, .written, .written])
        XCTAssertEqual(l.firstPeople, 3)
        XCTAssertTrue(l.firstRoundDone)
    }

    func testAYesInSettingsWhileRequestsAreOutIsNotLost() async throws {
        try crowd(2)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        // The ledger changes on disk while three requests are out: each save reads it again.
        approve(cap: 2_000)
        for (n, p) in people.enumerated() {
            model.release(p)
            try await wait(seen.landed(n + 1))
        }
        _ = await end()
        XCTAssertEqual(ledger().approval?.cap, 2_000)
        XCTAssertEqual(ledger().people.count, 3)
    }

    func testAPersonWhoWentAwayDuringTheRequestIsNotSavedWhileTheTwoOthersAre() async throws {
        try crowd(2)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        var list = PeopleStore.peek(in: paths.people) ?? []
        list.removeAll { PersonNames.first($0.displayName) == people[1] }
        try PeopleStore(directory: paths.people).replaceAll(list)
        for (n, p) in people.enumerated() {
            model.release(p)
            try await wait(seen.landed(n + 1))
        }
        let out = await end()
        XCTAssertEqual([out.written, out.notSaved, out.failed], [2, 1, 0])
        XCTAssertEqual(seen.saves.values, [people[0], people[2]])
        XCTAssertEqual(read(), [people[0], people[2]])
        XCTAssertEqual(ledger().people.count, 2, "nothing is noted of the person who went away")
        XCTAssertEqual(ledger().firstPeople, 3, "the request was sent and counts")
    }

    func testAReadFromAMeetingThatLeftDuringTheRequestIsNotSavedWhileTheTwoOthersAre() async throws {
        try crowd(2) { f in f.keep(f.usual("zebra", daysAgo: 3, subject: "the zebra carrier")) }
        let people = order(), who = ids(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        // Three requests are out, and one of Sam's meetings is deleted.
        try FileManager.default.removeItem(at: paths.callDirectory("zebra"))
        for (n, p) in people.enumerated() {
            model.release(p)
            try await wait(seen.landed(n + 1))
        }
        let out = await end()
        let others = people.filter { $0 != "Sam" }
        XCTAssertEqual([out.written, out.notSaved, out.failed], [2, 1, 0])
        XCTAssertEqual(seen.saves.values, others, "the read was written from words that are gone")
        XCTAssertEqual(read(), Set(others))
        XCTAssertNil(ledger().people[who["Sam"] ?? ""], "nothing is noted: the person stays due")
        XCTAssertEqual(order(), ["Sam"])

        // The next run writes it from what is here.
        start(HeldReadModel(answers: .good))
        let next = await end()
        XCTAssertEqual([next.tried, next.written], [1, 1])
        XCTAssertEqual(read(), Set(people))
    }

    // MARK: A call

    func testACallThatStartsCancelsNothingAndTheRequestsThatAreOutAreSavedAndNoNewRequestStarts() async throws {
        try crowd(3)
        let people = order(), model = HeldReadModel(), dollars = HeldReadModel.Dollars(), seen = Seen(), call = TurnedFlag()
        model.dollars = dollars
        start(model, seen: seen, spent: { _ in dollars.now }, isLive: { call.isOn })
        try await wait(model.arrived(3))
        call.set()
        // The provider bills a request that is cancelled: the three run to their end, and their reads are kept.
        for (n, p) in people.prefix(3).enumerated() {
            model.release(p)
            try await wait(seen.landed(n + 1))
        }
        let out = await end()
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual(model.cancelled, 0, "no request is cancelled")
        XCTAssertEqual(model.asked.count, 3, "no new request starts")
        XCTAssertEqual([out.tried, out.written, out.failed, out.notSaved, out.cancelled], [3, 3, 0, 0, 0])
        XCTAssertEqual(seen.saves.values, Array(people.prefix(3)), "each answer is saved as any answer, in the order of the answers")
        XCTAssertEqual(read(), Set(people.prefix(3)))
        let l = ledger()
        XCTAssertEqual(l.people.values.filter { $0.result == .written }.count, 3)
        XCTAssertEqual(l.spent, 3, accuracy: 0.000_1, "their dollars go to the ledger as for any answer")
        XCTAssertEqual(l.firstPeople, 3)
        XCTAssertFalse(l.firstRoundDone)
        XCTAssertEqual(seen.progress.values.map(\.done), [0, 1, 2, 3])
        XCTAssertEqual(order(), [people[3]], "the person who did not start stays due")

        // After the call, the next run writes the last one.
        start(HeldReadModel(answers: .good), spent: { _ in 0 })
        let after = await end()
        XCTAssertEqual([after.tried, after.written], [1, 1])
        XCTAssertTrue(ledger().firstRoundDone)
    }

    func testAFailureOfARequestThatIsOutDuringACallCountsAsUsual() async throws {
        try crowd(3)
        let people = order(), who = ids(), model = HeldReadModel(), seen = Seen(), call = TurnedFlag()
        start(model, seen: seen, isLive: { call.isOn })
        try await wait(model.arrived(3))
        call.set()
        model.release(people[0], .fails)
        try await wait(seen.landed(1))
        model.release(people[1])
        model.release(people[2])
        let out = await end()
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual([out.written, out.failed, out.cancelled], [2, 1, 0])
        XCTAssertEqual(ledger().people[who[people[0]] ?? ""]?.failures, 1)
        XCTAssertEqual(model.asked.count, 3)
    }

    func testTheSwitchThatGoesOffCancelsNothingAndStartsNoNewRequest() async throws {
        try crowd(3)
        let people = order(), model = HeldReadModel(), seen = Seen(), off = TurnedFlag()
        start(model, seen: seen, isOn: { !off.isOn })
        try await wait(model.arrived(3))
        off.set()
        for (n, p) in people.prefix(3).enumerated() {
            model.release(p)
            try await wait(seen.landed(n + 1))
        }
        let out = await end()
        XCTAssertEqual(out.stopped, "the coach is off")
        XCTAssertEqual(model.cancelled, 0)
        XCTAssertEqual(model.asked.count, 3)
        // As with one request at a time: the run asks the switch before each person, and a read that was paid
        // for is kept. With the reads off it shows nowhere.
        XCTAssertEqual([out.written, out.failed, out.cancelled], [3, 0, 0])
        XCTAssertEqual(ledger().people.count, 3)
    }

    func testNoSecondTryStartsDuringACall() async throws {
        try crowd(1)
        let people = order(), who = ids(), model = HeldReadModel(), seen = Seen(), call = TurnedFlag()
        start(model, seen: seen, isLive: { call.isOn })
        try await wait(model.arrived(2))
        call.set()
        // The reply was cut off and billed. Its shorter second try is a new request.
        model.release(people[0], .cutOff)
        try await wait(seen.landed(1))
        XCTAssertEqual(model.asked.count, 2, "no second try")
        model.release(people[1])
        let out = await end()
        XCTAssertEqual(model.asked.count, 2)
        XCTAssertEqual([out.written, out.failed], [1, 1], "the reply that was cut off is the person's failure for now, as at the cap")
        XCTAssertEqual(ledger().people[who[people[0]] ?? ""]?.result, .failed)
    }

    func testNoSecondTryStartsAfterTheSwitchWentOff() async throws {
        try crowd(0)
        let people = order(), model = HeldReadModel(), seen = Seen(), off = TurnedFlag()
        start(model, seen: seen, isOn: { !off.isOn })
        try await wait(model.arrived(1))
        off.set()
        model.release(people[0], .cutOff)
        let out = await end()
        XCTAssertEqual(model.asked.count, 1)
        XCTAssertEqual(out.failed, 1)
    }

    func testAPersonWhomTheProviderDidNotTakeIsNotTriedAgainDuringACall() async throws {
        try crowd(1)
        let people = order(), model = HeldReadModel(), seen = Seen(), call = TurnedFlag()
        start(model, seen: seen, isLive: { call.isOn })
        try await wait(model.arrived(2))
        let answer = seen.nextAnswer()
        model.release(people[0], .busy)
        try await wait(answer)
        call.set()
        model.release(people[1])
        let out = await end()
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual(model.asked.count, 2, "the one more try is a new request")
        XCTAssertEqual([out.written, out.failed, out.busy], [1, 0, 1])
        XCTAssertEqual(order(), [people[0]], "due at the next run")
    }

    // MARK: The run's own task is cancelled

    func testARunWhoseOwnTaskIsCancelledEndsItsRequestsAndSavesNothingAndCountsNoFailure() async throws {
        try crowd(3)
        var l = ledger()
        l.approval = PersonReadLedger.Approval(date: now, model: fable, cap: 1_000, people: 4)
        l.save(to: paths.coach)
        let model = HeldReadModel(), dollars = HeldReadModel.Dollars(), seen = Seen()
        model.dollars = dollars
        start(model, seen: seen, spent: { _ in dollars.now })
        try await wait(model.arrived(3))
        // The app quits.
        running?.cancel()
        let out = await end()
        XCTAssertEqual(out.stopped, "the run was cancelled")
        XCTAssertEqual(model.cancelled, 3, "each request that was out ended with its task")
        XCTAssertEqual(model.asked.count, 3, "no new request starts")
        XCTAssertEqual([out.tried, out.written, out.failed, out.notSaved, out.cancelled], [3, 0, 0, 0, 3])
        XCTAssertTrue(seen.saves.values.isEmpty)
        XCTAssertTrue(read().isEmpty)
        l = ledger()
        XCTAssertTrue(l.people.isEmpty, "a cancelled request is no failure of the person: nothing is noted, and the person stays due")
        XCTAssertEqual(l.spent, 1.5, accuracy: 0.000_1, "what the cancelled requests cost counts against the cap of the yes")
        XCTAssertEqual(l.firstPeople, 0, "a request that was cancelled is no request of the round")
        XCTAssertEqual(l.approval?.people, 4, "and it takes nobody off the count of people of the yes")
        XCTAssertFalse(l.firstRoundDone)
        XCTAssertEqual(seen.progress.values.map(\.done), [0], "nobody is done")
        XCTAssertEqual(due().count, 4)
    }

    func testARequestThatDoesNotEndWhenItsTaskIsCancelledIsNotSavedWhenItComesBack() async throws {
        try crowd(2)
        let people = order(), model = HeldReadModel(deaf: true), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        running?.cancel()
        try await wait(model.sawCancel(3))
        // The client did not end with its task: its answers come after the stop.
        people.forEach { model.release($0) }
        let out = await end()
        XCTAssertEqual(out.stopped, "the run was cancelled")
        XCTAssertEqual([out.written, out.cancelled, out.failed], [0, 3, 0])
        XCTAssertTrue(seen.saves.values.isEmpty)
        XCTAssertTrue(read().isEmpty)
        XCTAssertTrue(ledger().people.isEmpty)
    }

    // MARK: Failures

    func testTwoFailuresInTheOrderOfTheAnswersEndTheRunAndAGoodAnswerThatIsOutIsStillSaved() async throws {
        try crowd(4)
        let people = order(), who = ids(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        // One failure does not end the run: the next person starts.
        model.release(people[1], .fails)
        try await wait(model.arrived(4))
        XCTAssertEqual(model.asked[3], people[3])
        model.release(people[2], .fails)
        try await wait(seen.landed(2))
        // The two that are out may end, and they are saved.
        model.release(people[0])
        model.release(people[3])
        let out = await end()
        XCTAssertEqual(out.stopped, "an error")
        XCTAssertEqual(model.asked.count, 4, "no new request after the second failure")
        XCTAssertEqual([out.tried, out.failed, out.written], [4, 2, 2])
        XCTAssertEqual(read(), [people[0], people[3]])
        let l = ledger()
        XCTAssertEqual(l.people.values.filter { $0.result == .failed }.count, 2)
        XCTAssertEqual(l.people[who[people[1]] ?? ""]?.failures, 1, "each person's own count, as before")
        XCTAssertNil(l.people[who[people[4]] ?? ""], "the last person stays due")
        XCTAssertFalse(l.firstRoundDone)
        let done = seen.progress.values.map(\.done)
        XCTAssertEqual(done, done.sorted(), "the count never goes back")
    }

    func testAGoodAnswerBetweenTwoFailuresKeepsTheRunGoing() async throws {
        try crowd(4)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        model.release(people[0], .fails)
        try await wait(seen.landed(1))
        model.release(people[1])
        try await wait(seen.landed(2))
        model.release(people[2], .fails)
        try await wait(model.arrived(5))
        model.release(people[3])
        model.release(people[4])
        let out = await end()
        XCTAssertNil(out.stopped)
        XCTAssertEqual([out.tried, out.failed, out.written], [5, 2, 3])
    }

    // MARK: A provider with no room

    func testTooManyRequestsDropsTheWidthToOneAndTriesThePersonAgainOnceAndCountsNoFailure() async throws {
        try crowd(4)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        let answer = seen.nextAnswer()
        model.release(people[0], .busy)
        try await wait(answer)
        // The two others that are out end first.
        model.release(people[1])
        try await wait(seen.landed(1))
        XCTAssertEqual(model.asked.count, 3, "nobody starts beside the one that is still out")
        model.release(people[2])
        try await wait(model.arrived(4))
        model.resetMost()
        XCTAssertEqual(model.asked[3], people[0], "tried again before the next person, after the others that were out ended")
        XCTAssertEqual(seen.saves.values.count, 2)
        model.release(people[0])
        try await wait(model.arrived(5))
        XCTAssertEqual(model.asked[4], people[3])
        model.release(people[3])
        try await wait(model.arrived(6))
        model.release(people[4])
        let out = await end()
        XCTAssertEqual(model.most, 1, "one at a time for the rest of the run")
        XCTAssertNil(out.stopped)
        XCTAssertEqual([out.tried, out.written, out.failed, out.busy], [5, 5, 0, 1], "a person is tried once, whatever the requests")
        let l = ledger()
        XCTAssertEqual(l.people.values.filter { $0.result == .failed }.count, 0)
        XCTAssertEqual(l.firstPeople, 5, "the request that the provider did not take is not a person of the round")
        XCTAssertTrue(l.firstRoundDone)
        XCTAssertEqual(seen.progress.values.map(\.done), Array(0...5))
    }

    func testASecondTooManyRequestsAfterAReplyLeavesThePersonForTheNextRunWithNoFailure() async throws {
        try crowd(3)
        let people = order(), who = ids(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        var answer = seen.nextAnswer()
        model.release(people[1], .busy)
        try await wait(answer)
        model.release(people[0])
        try await wait(seen.landed(1))
        model.release(people[2])
        try await wait(model.arrived(4))
        XCTAssertEqual(model.asked[3], people[1])
        answer = seen.nextAnswer()
        model.release(people[1], .busy)
        try await wait(answer)
        // Replies came between the two: the run goes on with the next person, and this one waits for the next run.
        try await wait(model.arrived(5))
        XCTAssertEqual(model.asked[4], people[3])
        model.release(people[3])
        let out = await end()
        XCTAssertEqual(model.asked.filter { $0 == people[1] }.count, 2, "once more in this run, and not a third time")
        XCTAssertEqual([out.tried, out.written, out.failed, out.busy], [4, 3, 0, 2])
        XCTAssertNil(out.stopped, "the run goes on with the others")
        var l = ledger()
        XCTAssertNil(l.people[who[people[1]] ?? ""], "nothing is noted of the person: due at the next run, with no wait")
        XCTAssertEqual(l.firstPeople, 3)
        XCTAssertFalse(l.firstRoundDone, "one person of the round has no read of now")
        XCTAssertNotEqual(out.decision, .done)
        XCTAssertEqual(out.progress, PersonReadBacklog.Progress(done: 3, of: 4))
        let done = seen.progress.values.map(\.done)
        XCTAssertEqual(done, done.sorted())
        XCTAssertEqual(due().map { PersonNames.first($0.name) }, [people[1]])

        // The next run writes the read, and the round is done.
        start(HeldReadModel(answers: .good))
        let next = await end()
        XCTAssertEqual([next.tried, next.written], [1, 1])
        l = ledger()
        XCTAssertTrue(l.firstRoundDone)
        XCTAssertEqual(next.decision, .done)
    }

    func testAProviderThatIsBusyForEveryRequestGetsThreeRequestsAtThreeAtOnceAndNoPersonGetsAFailure() async throws {
        try crowd(12)
        let model = HeldReadModel(answers: .busy), seen = Seen()
        start(model, seen: seen)
        let out = await end()
        // The three that were out. The second answer ends the run before anybody is tried again.
        XCTAssertEqual(model.asked.count, 3)
        XCTAssertEqual(Set(model.asked).count, 3)
        XCTAssertEqual(out.stopped, "the provider is busy")
        XCTAssertEqual([out.tried, out.written, out.failed, out.busy], [3, 0, 0, 3])
        let l = ledger()
        XCTAssertTrue(l.people.isEmpty, "no failure of any person, and no wait of 20 hours")
        XCTAssertEqual(l.firstPeople, 0)
        XCTAssertFalse(l.firstRoundDone)
        XCTAssertEqual(seen.progress.values.map(\.done), [0])
        XCTAssertEqual(due().count, 13, "the next run starts fresh")

        // The next run does the same, and no more.
        let next = HeldReadModel(answers: .busy)
        start(next)
        _ = await end()
        XCTAssertEqual(next.asked.count, 3)
    }

    func testAProviderThatIsBusyForEveryRequestGetsTwoRequestsAtOneAtATime() async throws {
        try crowd(12)
        let people = order(), model = HeldReadModel(answers: .busy)
        start(model, width: 1)
        let out = await end()
        XCTAssertEqual(model.asked, [people[0], people[0]], "the person, and the person's one more try")
        XCTAssertEqual(out.stopped, "the provider is busy")
        XCTAssertEqual([out.tried, out.failed, out.busy], [1, 0, 2])
        XCTAssertTrue(ledger().people.isEmpty)
    }

    func testAReplyBetweenTwoBusyAnswersKeepsTheRunGoing() async throws {
        try crowd(3)
        let people = order(), model = HeldReadModel(), seen = Seen()
        start(model, seen: seen)
        try await wait(model.arrived(3))
        var answer = seen.nextAnswer()
        model.release(people[0], .busy)
        try await wait(answer)
        model.release(people[1])
        try await wait(seen.landed(1))
        answer = seen.nextAnswer()
        model.release(people[2], .busy)
        try await wait(answer)
        // One at a time now: the two are tried again, in the order of their answers, then the last person.
        for (n, p) in [people[0], people[2], people[3]].enumerated() {
            try await wait(model.arrived(4 + n))
            XCTAssertEqual(model.asked[3 + n], p)
            model.release(p)
        }
        let out = await end()
        XCTAssertNil(out.stopped)
        XCTAssertEqual([out.tried, out.written, out.failed, out.busy], [4, 4, 0, 2])
    }

    func testTooManyRequestsWithAPriceThatIsNotKnownGivesThePersonBackToTheCount() async throws {
        try crowd(1)
        var l = ledger()
        l.approval = PersonReadLedger.Approval(date: now, model: "some/new-model", cap: nil, people: 2)
        l.save(to: paths.coach)
        let people = order(), model = HeldReadModel(answers: .good)
        model.answer(people[0], with: [.busy])
        let time = now, paths = paths
        let out = await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: "some/new-model", service: .openrouter,
                                          now: { time }, spent: { _ in 0 }, isLive: { false })
        XCTAssertEqual([out.tried, out.written, out.busy], [2, 2, 1], "the yes was for 2 people, and both have their read")
        XCTAssertEqual(model.asked.count, 3)
        XCTAssertEqual(ledger().approval?.people, 0)
        XCTAssertTrue(ledger().firstRoundDone)
    }

    // MARK: One at a time

    func testAModelWithASmallContextGetsOneRequestAtATime() async throws {
        try crowd(2)
        let model = HeldSmallReadModel()
        start(model)
        for n in 1...3 {
            try await wait(model.arrived(n))
            XCTAssertEqual(model.flying.count, 1)
            model.release(model.asked[n - 1])
        }
        let out = await end()
        XCTAssertEqual(model.most, 1)
        XCTAssertEqual(out.written, 3)
    }

    func testAModelOnThisMacGetsOneRequestAtATime() async throws {
        try crowd(2)
        var l = ledger()
        l.approval = PersonReadLedger.Approval(date: now, model: fable, cap: 0, people: nil)
        l.save(to: paths.coach)
        let people = order(), model = HeldReadModel()
        start(model, service: .local)
        for n in 1...3 {
            try await wait(model.arrived(n))
            XCTAssertEqual(model.flying.count, 1)
            XCTAssertEqual(model.asked[n - 1], people[n - 1], "the order of today")
            model.release(model.asked[n - 1])
        }
        let out = await end()
        XCTAssertEqual(model.most, 1)
        XCTAssertEqual(out.written, 3)
    }

    // MARK: The run's line

    func testTheLineOfTheRunCountsWhatWasCancelledAndWhatTheProviderDidNotTake() {
        var out = PersonReadRun.Outcome()
        (out.tried, out.written, out.failed, out.requests) = (5, 2, 0, 2)
        XCTAssertEqual(PeopleSteps.line(out), "Person reads: 5 people tried, 2 written, 0 failed, 2 requests")
        out.cancelled = 3
        out.stopped = "the run was cancelled"
        XCTAssertEqual(PeopleSteps.line(out), "Person reads: 5 people tried, 2 written, 0 failed, 2 requests, 3 cancelled, stopped: the run was cancelled")
        out = PersonReadRun.Outcome()
        (out.tried, out.written, out.requests, out.busy) = (4, 3, 3, 2)
        XCTAssertEqual(PeopleSteps.line(out), "Person reads: 4 people tried, 3 written, 0 failed, 3 requests, 2 not taken by the provider")
        out.stopped = "the provider is busy"
        XCTAssertEqual(PeopleSteps.line(out), "Person reads: 4 people tried, 3 written, 0 failed, 3 requests, 2 not taken by the provider, stopped: the provider is busy")
    }
}
