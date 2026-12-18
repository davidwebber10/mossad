import XCTest
@testable import MossadCore

/// The portrait step: when a portrait is due, what a run sends, and what it saves. Stub models and a temp folder.
final class PersonPortraitRunTests: XCTestCase {
    private var world: PersonPageWorld!
    private var paths: Paths { world.paths }
    private let now = PersonPageWorld.now
    private let model = "claude-fable-5-2"

    /// A clock that a test can move.
    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private final class Flag: @unchecked Sendable {
        var on = false
        var dollars = 0.0
        /// How often the run read the meetings, and how often it asked whether a call records.
        var loads = 0
        var asks = 0
        /// Runs at each ask, with its number from 1.
        var atAsk: ((Int) -> Void)?
    }

    /// A model of small context, such as Apple's: the same answers as the stub it holds.
    private struct SmallModel: ContextLimitedModel {
        let inner: PortraitStubModel
        func contextTokens() async -> Int { 4_096 }
        func tokenCount(_ text: String) async -> Int { text.count / 3 }
        func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
            try await inner.json(system: system, user: user, schema: schema, effort: effort, purpose: purpose, as: Output.self)
        }
        func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                      execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
    }

    private var clock: Clock!

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
        clock = Clock(now)
        for r in world.records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(world.people)
    }

    private var store: PersonaStore { PersonaStore(paths: paths) }
    private var saved: CoachPeople { CoachPeople.read(paths: paths) }
    private func persona(_ id: String) -> Persona? { store.persona(of: id, saved: saved) }
    private var ledger: PersonPortraitLedger? { PersonReadLedger.load(from: paths.coach).portraits }

    private func run(_ stub: PortraitStubModel, model: String? = nil, service: UsageEvent.Service = .claude, live: Flag = Flag(), on: Bool = true,
                     spent: Flag = Flag(), small: Bool = false) async -> PersonPortraitRun.Outcome {
        let clock = clock!
        let llm: any LanguageModel = small ? SmallModel(inner: stub) : stub
        return await PersonPortraitRun.run(llm: llm, paths: paths, owner: PersonPageWorld.owner, model: model ?? self.model, service: service, now: { clock.now },
                                           calendar: PersonPageWorld.calendar, spent: { _ in spent.dollars },
                                           isLive: { live.asks += 1; live.atAsk?(live.asks); return live.on }, isOn: { on },
                                           meetings: { paths, owner in live.loads += 1; return PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: []) })
    }

    /// The coach reviewed a call: the cheap sign that the owner has new calls.
    private func review(_ ids: [String], daysAfter: Double) throws {
        var coach = try CoachProfile.load(from: paths.coach)
        for id in ids {
            coach.history.append(CoachHistoryEntry(callID: id, title: "T", date: now.addingTimeInterval(daysAfter * 86_400), headline: "H", focusProgress: nil,
                                                   delivery: nil, value: nil, score: nil))
        }
        try coach.save(to: paths.coach)
    }

    /// The read of a person in the coach's memory, changed.
    private func changeRead(_ name: String = "Sam Carter", _ change: (inout PersonBrief?) -> Void) throws {
        var coach = try CoachProfile.load(from: paths.coach)
        change(&coach.people[name, default: CoachPerson(note: "", calls: 6, lastSeen: now)].brief)
        try coach.save(to: paths.coach)
    }

    /// Lou gets a read too, from fewer calls than Sam's.
    private func giveLouARead() throws {
        var coach = try CoachProfile.load(from: paths.coach)
        var note = CoachPerson(note: "", calls: 6, lastSeen: now)
        note.person = "id-lou"
        note.brief = PersonBrief(headline: "Lou plans a week ahead.", sections: [PersonBrief.Section(title: "How Lou thinks", points: [PersonBrief.Point(text: "Lou asks for the date first.", moments: [])])],
                                 calls: 6, updated: now)
        coach.people["Lou Park"] = note
        try coach.save(to: paths.coach)
    }

    /// The owner's dials are there: a test of the people's requests alone.
    private func giveTheOwnerDials() throws {
        var file = try XCTUnwrap(store.load("id-owner"))
        file.portrait = PersonaPortrait(dials: [], calls: 40, readUpdated: now, written: now)
        try store.save(file)
    }

    // MARK: When a portrait is due

    func testAPersonIsDueWithNoPortraitAChangedReadOrAnEmptiedArchetype() {
        let portrait = PersonaPortrait(dials: [], calls: 6, readUpdated: now, written: now)
        let ok = PersonaArchetype(name: "The Baseline Keeper", line: "L.", superpower: "S", kryptonite: "K", written: now, fromRead: true)
        func due(_ p: PersonaPortrait?, _ a: PersonaArchetype?, read: Date, last: PersonPortraitLedger.Try? = nil, at: Date? = nil) -> Bool {
            PersonPortraitDue.person(portrait: p, archetype: a, readUpdated: read, last: last, now: at ?? now)
        }
        XCTAssertTrue(due(nil, nil, read: now), "no portrait")
        XCTAssertFalse(due(portrait, ok, read: now), "the portrait of this read")
        XCTAssertFalse(due(portrait, ok, read: now.addingTimeInterval(0.4)), "a date that lost its part of a second is the same read")
        XCTAssertTrue(due(portrait, ok, read: now.addingTimeInterval(86_400)), "the read was written again")
        var refused = ok
        XCTAssertTrue(refused.refuse(now: now))
        XCTAssertTrue(due(portrait, refused, read: now), "\"Not right\" waits for a new name")
        var twice = refused
        twice.refusals = PersonaArchetype.maxRefusals
        XCTAssertFalse(due(portrait, twice, read: now), "two in a row: no more names for this read")
        let empty = PersonaArchetype(name: "", line: "", superpower: "", kryptonite: "", written: now, refused: ["otherPerson"], fromRead: true)
        XCTAssertFalse(due(portrait, empty, read: now), "an answer refused two times waits for the next read")
        XCTAssertTrue(due(portrait, empty, read: now.addingTimeInterval(86_400)))

        // A point of the read that an item stands on left the read: due, with the same date of the read.
        let onPoint = PersonaPortrait(dials: [.init(dimension: "risk", place: .right, points: ["r2"])], calls: 6, readUpdated: now, written: now)
        XCTAssertFalse(PersonPortraitDue.person(portrait: onPoint, archetype: ok, readUpdated: now, points: ["r1", "r2"], last: nil, now: now))
        XCTAssertTrue(PersonPortraitDue.person(portrait: onPoint, archetype: ok, readUpdated: now, points: ["r1"], last: nil, now: now))

        // A request that failed waits 20 hours, and 3 in a row wait for the next read.
        let failed = PersonPortraitLedger.Try(date: now, failures: 1, readUpdated: now)
        XCTAssertFalse(due(nil, nil, read: now, last: failed, at: now.addingTimeInterval(19 * 3600)))
        XCTAssertTrue(due(nil, nil, read: now, last: failed, at: now.addingTimeInterval(20 * 3600)))
        let three = PersonPortraitLedger.Try(date: now, failures: 3, readUpdated: now)
        XCTAssertFalse(due(nil, nil, read: now, last: three, at: now.addingTimeInterval(90 * 86_400)))
        XCTAssertTrue(due(nil, nil, read: now.addingTimeInterval(86_400), last: three, at: now.addingTimeInterval(86_400)), "the next read starts again")
    }

    func testTheOwnerIsDueWithNoDialsOrAfter14DaysAnd5Calls() {
        func due(_ written: Date?, calls: Int, last: PersonPortraitLedger.Try? = nil, at: Date? = nil) -> Bool {
            PersonPortraitDue.owner(portrait: written.map { PersonaPortrait(dials: [], calls: 40, readUpdated: $0, written: $0) }, callsSince: calls, last: last, now: at ?? now)
        }
        XCTAssertTrue(due(nil, calls: 0))
        XCTAssertFalse(due(now.addingTimeInterval(-13 * 86_400), calls: 20), "14 days")
        XCTAssertFalse(due(now.addingTimeInterval(-14 * 86_400), calls: 4), "and 5 calls written since")
        XCTAssertTrue(due(now.addingTimeInterval(-14 * 86_400), calls: 5))
        let failed = PersonPortraitLedger.Try(date: now, failures: 1)
        XCTAssertFalse(due(nil, calls: 9, last: failed, at: now.addingTimeInterval(19 * 3600)))
        XCTAssertTrue(due(nil, calls: 9, last: failed, at: now.addingTimeInterval(20 * 3600)))
        let three = PersonPortraitLedger.Try(date: now, failures: 3)
        XCTAssertFalse(due(nil, calls: 9, last: three, at: now.addingTimeInterval(13 * 86_400)))
        XCTAssertTrue(due(nil, calls: 9, last: three, at: now.addingTimeInterval(14 * 86_400)))
    }

    func testTheLedgersOwnLinesAreAdditive() throws {
        // A file of before the portraits reads, and a file with them reads in full.
        let old = try JSONDecoder.coach.decode(PersonReadLedger.self, from: Data(#"{"people":{},"spent":1.5,"firstRoundDone":true}"#.utf8))
        XCTAssertNil(old.portraits)
        XCTAssertTrue(old.firstRoundDone)
        var ledger = PersonReadLedger()
        var own = PersonPortraitLedger()
        own.people["id-sam"] = .init(date: now, failures: 2, readUpdated: now)
        own.note(dollars: 0.4, at: now.addingTimeInterval(-31 * 86_400))
        own.note(dollars: 0.25, at: now)
        ledger.portraits = own
        ledger.save(to: paths.coach)
        let back = try XCTUnwrap(PersonReadLedger.load(from: paths.coach).portraits)
        XCTAssertEqual(back.people["id-sam"]?.failures, 2)
        XCTAssertEqual(back.spends.count, 1, "a spend of more than 30 days ago is gone")
        XCTAssertEqual(back.spent(now: now), 0.25, accuracy: 0.000_01)
        // A part that does not decode loses only itself.
        let odd = try JSONDecoder.coach.decode(PersonReadLedger.self, from: Data(#"{"firstRoundDone":true,"portraits":{"people":7,"spends":"x"}}"#.utf8))
        XCTAssertTrue(odd.firstRoundDone)
        XCTAssertEqual(odd.portraits?.people, [:])
    }

    // MARK: A run

    func testARunWritesTheOwnersDialsFirstThenThePortraitOfEachPersonWithAReadThatShows() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let spent = Flag()
        stub.during = { _ in spent.dollars += 0.5 }
        var out = await run(stub, spent: spent)
        XCTAssertEqual(stub.users.count, 2)
        XCTAssertFalse(stub.users[0].contains("P1"), "the owner's request is first")
        XCTAssertTrue(stub.users[1].hasPrefix("P1's first name: Sam\n"))
        XCTAssertEqual(stub.purposes, [.coach, .coach])
        XCTAssertEqual(out.due, 1, "Sam alone: no read of now for Ana, none for Lou, Dana keeps no read, the two Lee Parks share a name")
        XCTAssertEqual([out.requests, out.people, out.archetypes, out.refused, out.failed, out.notSaved], [2, 1, 1, 0, 0, 0])
        XCTAssertTrue(out.owner)
        XCTAssertNil(out.stopped)
        XCTAssertEqual(out.line, "Person portrait: 1 due, 2 requests, 1 portraits, 1 archetypes, 0 refused, the owner's dials written, 0 failed, 0 not saved")

        let mine = try XCTUnwrap(persona("id-owner")?.portrait)
        XCTAssertEqual(mine.dials.map(\.dimension), ["order", "pace"], "a dial with lines from one call is no dial")
        XCTAssertEqual(mine.dials.first?.place, .leansRight)
        XCTAssertEqual(mine.dials.first?.moments.count, 2)
        XCTAssertTrue(mine.chips.isEmpty)
        XCTAssertNil(persona("id-owner")?.archetype, "the owner gets no archetype")
        XCTAssertFalse(try XCTUnwrap(store.load("id-owner")).evidence.isEmpty, "the owner's counted habits stay in the file")

        let sam = try XCTUnwrap(persona("id-sam"))
        XCTAssertEqual(sam.archetype?.name, "The Baseline Keeper")
        XCTAssertEqual(sam.archetype?.fromRead, true)
        XCTAssertEqual(sam.portrait?.dials.count, 5)
        XCTAssertEqual(sam.portrait?.readUpdated, world.samRead.updated)
        XCTAssertFalse(sam.evidence.isEmpty, "the counted habits stay")
        XCTAssertEqual(try XCTUnwrap(ledger).spent(now: now), 1.0, accuracy: 0.000_01, "what the requests cost is counted for the cap")
        XCTAssertNil(ledger?.people["id-sam"])
        XCTAssertTrue(PersonReadLedger.load(from: paths.coach).firstRoundDone, "the reads' own lines are as they were")

        // The page shows it.
        let page = try XCTUnwrap(world.tools(records: world.records).personPage("id-sam", calendar: PersonPageWorld.calendar))
        XCTAssertEqual(page.archetype?.name, "The Baseline Keeper")
        XCTAssertEqual(page.archetypeChips.map(\.words), ["Asks for the baseline", "Names the risk first", "Comes back in two days"])

        // Nothing is due now, and nothing is sent.
        out = await run(stub)
        XCTAssertEqual(stub.users.count, 2)
        XCTAssertEqual(out.due, 0)
        XCTAssertNil(out.line)
    }

    func testAReadThatWasWrittenAgainAndANotRightMakeThePortraitDueAgain() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good, PersonPortraitWriterTests.good.merging(["name": "The Source Checker"]) { _, new in new }])
        _ = await run(stub)
        XCTAssertEqual(stub.personRequests.count, 1)

        // "Not right": one more request, which names the refused name.
        XCTAssertTrue(try store.refuseArchetype(of: "id-sam", saved: saved, now: now))
        XCTAssertNil(world.tools(records: world.records).personPage("id-sam", calendar: PersonPageWorld.calendar)?.archetype)
        var out = await run(stub)
        XCTAssertEqual(out.due, 1)
        XCTAssertEqual(stub.personRequests.count, 2)
        XCTAssertTrue(stub.personRequests[1].contains("The Owner refused these names, never use them: The Baseline Keeper"))
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Source Checker")
        XCTAssertEqual(persona("id-sam")?.archetype?.refusals, 1)

        // The read written again: due, with the name of now, and the count of "Not right" starts again.
        try changeRead { $0?.updated = self.now.addingTimeInterval(86_400) }
        out = await run(stub)
        XCTAssertEqual(out.people, 1)
        XCTAssertEqual(stub.personRequests.count, 3)
        XCTAssertTrue(stub.personRequests[2].contains("The name now: The Source Checker. Keep it when it still fits."))
        XCTAssertEqual(persona("id-sam")?.portrait?.readUpdated, now.addingTimeInterval(86_400))
        XCTAssertEqual(persona("id-sam")?.archetype?.refusals, 0)
        XCTAssertEqual(stub.ownerRequests.count, 1, "the owner's dials are 0 days old")
    }

    func testNotRightOnAPointOfTheReadMakesThePortraitDueWithNoNewRead() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good, PersonPortraitWriterTests.good.merging(["chips": [["words": "Asks for the baseline", "from": "R1"]],
            "kryptonite_from": "R1", "dials": [["id": "order", "place": "left", "from": ["R1"]]]]) { _, new in new }])
        _ = await run(stub)
        XCTAssertEqual(stub.personRequests.count, 1)
        let read = world.samRead
        let risk = PersonPageData.id(of: read.sections[0].points[1])
        XCTAssertEqual(persona("id-sam")?.portrait?.dials.first { $0.dimension == "risk" }?.points, [risk])
        func page() -> PersonPageData? { world.tools(records: world.records).personPage("id-sam", calendar: PersonPageWorld.calendar) }
        XCTAssertEqual(page()?.archetypeChips.map(\.words), ["Asks for the baseline", "Names the risk first", "Comes back in two days"])

        var coach = try CoachProfile.load(from: paths.coach)
        XCTAssertTrue(coach.notRight(point: risk, of: "Sam Carter", people: saved, now: now))
        try coach.save(to: paths.coach)
        // Off the page at once, with no request.
        XCTAssertEqual(page()?.archetypeChips.map(\.words), ["Asks for the baseline", "Comes back in two days"])
        XCTAssertEqual(stub.personRequests.count, 1)

        // Due again, though the read's date is the same: one request, from the read of now.
        let out = await run(stub)
        XCTAssertEqual([out.due, out.people], [1, 1])
        XCTAssertEqual(stub.personRequests.count, 2)
        XCTAssertFalse(stub.personRequests[1].contains("looks for what can go wrong"), "the point is not in the request")
        let after = try XCTUnwrap(persona("id-sam")?.portrait)
        XCTAssertEqual(after.readUpdated, read.updated)
        XCTAssertFalse(after.isStale(read: try XCTUnwrap(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief).pointIDs))
        let none = await run(stub)
        XCTAssertEqual(none.due, 0)
        XCTAssertEqual(stub.personRequests.count, 2)
    }

    func testAPortraitFromAPointThatWasRefusedDuringTheRequestIsNotSaved() async throws {
        try giveTheOwnerDials()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let risk = PersonPageData.id(of: world.samRead.sections[0].points[1])
        let dir = paths.coach, people = saved, at = now
        stub.during = { _ in
            guard var coach = try? CoachProfile.load(from: dir) else { return }
            _ = coach.notRight(point: risk, of: "Sam Carter", people: people, now: at)
            try? coach.save(to: dir)
        }
        var out = await run(stub)
        XCTAssertEqual([out.people, out.notSaved], [0, 1])
        XCTAssertNil(persona("id-sam")?.portrait)
        stub.during = nil
        out = await run(stub)
        XCTAssertEqual(out.people, 1, "the next run asks from the read of now")
    }

    func testTheOwnersDialsAreWrittenAgainAfter14DaysAnd5Calls() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        _ = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 1)
        clock.now = now.addingTimeInterval(15 * 86_400)
        let quiet = Flag()
        _ = await run(stub, live: quiet)
        XCTAssertEqual(stub.ownerRequests.count, 1, "no call written since")
        XCTAssertEqual(quiet.loads, 0, "the coach reviewed no call since: no meeting is read to count them")
        try review((0..<5).map { "new\($0)" }, daysAfter: 1)
        _ = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 1, "the calls themselves decide: none is written since")
        for i in 0..<5 {
            var r = PersonPageWorld.call("new\(i)", daysAgo: -Double(i + 1), title: "Later \(i)", mine: PersonPageWorld.avery(), others: [PersonPageWorld.sam(PersonPageWorld.samLines(i))])
            r.status = .written
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        _ = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 2)
        XCTAssertEqual(persona("id-owner")?.portrait?.written, clock.now)
    }

    func testAFailedRequestWaits20HoursAndThreeInARowWaitForTheNextRead() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        stub.fails = true
        var out = await run(stub)
        XCTAssertEqual(stub.users.count, 2, "the owner's failure does not stop the people")
        XCTAssertEqual(out.failed, 2)
        XCTAssertFalse(out.owner)
        XCTAssertNil(persona("id-sam")?.portrait)
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Auditor", "the card of before stays")
        XCTAssertEqual(ledger?.people["id-sam"], .init(date: now, failures: 1, readUpdated: now))
        XCTAssertEqual(ledger?.owner?.failures, 1)

        clock.now = now.addingTimeInterval(19 * 3600)
        out = await run(stub)
        XCTAssertEqual(stub.users.count, 2, "not before 20 hours")
        XCTAssertEqual(out.due, 0)

        for step in 1...2 {
            clock.now = now.addingTimeInterval(Double(step) * 21 * 3600)
            _ = await run(stub)
        }
        XCTAssertEqual(stub.personRequests.count, 3)
        XCTAssertEqual(ledger?.people["id-sam"]?.failures, 3)
        clock.now = now.addingTimeInterval(10 * 86_400)
        stub.fails = false
        out = await run(stub)
        XCTAssertEqual(stub.personRequests.count, 3, "three in a row: the person waits for the next read")

        try changeRead { $0?.updated = self.now.addingTimeInterval(9 * 86_400) }
        out = await run(stub)
        XCTAssertEqual(stub.personRequests.count, 4)
        XCTAssertEqual(out.people, 1)
        XCTAssertNil(ledger?.people["id-sam"], "a success clears the count")
    }

    func testTwoPeopleInARowWhoseRequestFailsEndTheRunAndTheMostCallsGoFirst() async throws {
        try giveLouARead()
        let third = PersonPageWorld.person("id-kit", "Kit Moss")
        try PeopleStore(directory: paths.people).replaceAll(world.people + [third])
        try changeRead("Kit Moss") { $0 = PersonBrief(headline: "Kit decides fast.", sections: [], calls: 12, updated: self.now) }
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        stub.failsAt = [2, 3]
        let out = await run(stub)
        XCTAssertEqual(out.due, 3)
        XCTAssertEqual(stub.personRequests.count, 2)
        XCTAssertTrue(stub.personRequests[0].hasPrefix("P1's first name: Sam\n"), "30 calls")
        XCTAssertTrue(stub.personRequests[1].hasPrefix("P1's first name: Kit\n"), "12 calls, before Lou's 6")
        XCTAssertEqual(out.stopped, "an error")
        XCTAssertEqual(out.failed, 2)
    }

    // MARK: The cap

    func testAKnownPriceHasACapOf5DollarsIn30Days() async throws {
        var reads = PersonReadLedger.load(from: paths.coach)
        var own = PersonPortraitLedger()
        own.note(dollars: 4.999, at: now.addingTimeInterval(-29 * 86_400))
        reads.portraits = own
        reads.save(to: paths.coach)
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        var out = await run(stub)
        XCTAssertTrue(stub.users.isEmpty, "neither the owner's request nor a person's fits")
        XCTAssertEqual(out.stopped, "the cap")
        XCTAssertEqual(out.due, 1)
        XCTAssertEqual(out.line, "Person portrait: 1 due, 0 requests, 0 portraits, 0 archetypes, 0 refused, the owner's dials not written, 0 failed, 0 not saved, stopped: the cap")

        // The spend leaves the 30 days: the run goes.
        clock.now = now.addingTimeInterval(2 * 86_400)
        out = await run(stub)
        XCTAssertEqual(stub.users.count, 2)
        XCTAssertNil(out.stopped)
        XCTAssertEqual(PersonPortraitRun.capDollars, 5)
    }

    func testAPriceThatIsNotKnownAndAModelOnThisMacHaveNoCapOfDollars() async throws {
        for (name, service) in [("claude-made-up-9", UsageEvent.Service.claude), ("llama", .local)] {
            try setUpWithError()
            var reads = PersonReadLedger.load(from: paths.coach)
            var own = PersonPortraitLedger()
            own.note(dollars: 50, at: now)
            reads.portraits = own
            reads.save(to: paths.coach)
            let stub = PortraitStubModel([PersonPortraitWriterTests.good])
            let out = await run(stub, model: name, service: service)
            XCTAssertEqual(stub.personRequests.count, 1, "\(name): the counts are the only limit")
            XCTAssertEqual(stub.ownerRequests.count, service == .local ? 0 : 1, "the owner's pack is not for a model on this Mac")
            XCTAssertEqual(out.people, 1)
        }
        XCTAssertNil(PersonPortraitRun.room(nil, priceKnown: false, free: false, now: now))
        XCTAssertEqual(PersonPortraitRun.room(nil, priceKnown: true, free: false, now: now), 5)
    }

    func testARefusedAnswerIsAskedAgainOnlyWhenTheSecondRequestFitsInTheCap() async throws {
        let bad = PersonPortraitWriterTests.good.merging(["line": "P1 worries about her family."]) { _, new in new }
        var reads = PersonReadLedger.load(from: paths.coach)
        var own = PersonPortraitLedger()
        own.note(dollars: 4.9, at: now)
        reads.portraits = own
        reads.save(to: paths.coach)
        // The owner's dials are there: the person's request alone is in this test.
        try giveTheOwnerDials()
        let stub = PortraitStubModel([bad])
        let spent = Flag()
        stub.during = { _ in spent.dollars += 0.08 }
        let out = await run(stub, spent: spent)
        XCTAssertEqual(stub.users.count, 1, "the first request cost 8 cents: a second one does not fit in the 10 cents left")
        XCTAssertEqual(out.refused, 1)
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Auditor", "a counted archetype that shows stays")
        XCTAssertEqual(persona("id-sam")?.portrait?.dials.count, 5)
    }

    // MARK: What a run does not save

    func testNothingIsSavedForAPersonWhoWentAwayOrWhoseReadChangedDuringTheRequest() async throws {
        try giveTheOwnerDials()
        let people = PeopleStore(directory: paths.people)
        let all = world.people
        let changes: [(String, () throws -> Void)] = [
            ("keeps no read", { try people.replaceAll(all.map { var p = $0; if p.id.rawValue == "id-sam" { p.doNotProfile = true }; return p }) }),
            ("gone", { try people.replaceAll(all.filter { $0.id.rawValue != "id-sam" }) }),
            ("the read was written again", { try self.changeRead { $0?.updated = self.now.addingTimeInterval(60) } }),
            ("the read no longer shows", { try self.changeRead { $0 = nil } }),
        ]
        for (what, change) in changes {
            try people.replaceAll(all)
            try changeRead { $0 = self.world.samRead }
            let stub = PortraitStubModel([PersonPortraitWriterTests.good])
            stub.during = { _ in try? change() }
            let out = await run(stub)
            XCTAssertEqual(stub.users.count, 1, what)
            XCTAssertEqual(out.notSaved, 1, what)
            XCTAssertEqual(out.people, 0, what)
            XCTAssertNil(try store.load("id-sam")?.portrait, what)
            XCTAssertEqual(try store.load("id-sam")?.archetype?.name, "The Auditor", what)
            XCTAssertNil(ledger?.people["id-sam"], "\(what): nothing is noted, so the next run decides again")
        }
    }

    func testTheOwnersNotRightOrRenameDuringTheRequestWins() async throws {
        try giveTheOwnerDials()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let store = store, saved = saved, now = now
        stub.during = { _ in _ = try? store.renameArchetype(of: "id-sam", to: "The Number Friend", saved: saved, now: now) }
        let out = await run(stub)
        XCTAssertEqual(out.people, 1)
        XCTAssertEqual(out.archetypes, 0)
        let sam = try XCTUnwrap(persona("id-sam"))
        XCTAssertEqual(sam.archetype?.name, "The Number Friend", "the owner's name is not written over")
        XCTAssertEqual(sam.archetype?.ownerNamed, true)
        XCTAssertEqual(sam.portrait?.dials.count, 5, "the dials and chips of the answer are kept")
    }

    func testAMeetingThatLeftDuringTheRequestIsNoProof() async throws {
        try giveTheOwnerDials()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let dir = paths.callDirectory("c1")
        stub.during = { _ in try? FileManager.default.removeItem(at: dir) }
        _ = await run(stub)
        let portrait = try XCTUnwrap(persona("id-sam")?.portrait)
        let moments = portrait.dials.flatMap(\.moments) + portrait.chips.flatMap(\.moments) + portrait.superpowerMoments + portrait.kryptoniteMoments
        XCTAssertFalse(moments.isEmpty)
        XCTAssertFalse(moments.contains { $0.callID == "c1" })
        XCTAssertEqual(portrait.dials.count, 5, "the dial stays, with one proof fewer")
    }

    func testADeleteAndAMoveTakeACallsMomentsOutOfThePortraits() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        _ = await run(stub)
        func moments(_ id: String) -> [PersonaPointer] {
            guard let p = persona(id)?.portrait else { return [] }
            return p.dials.flatMap(\.moments) + p.chips.flatMap(\.moments) + p.superpowerMoments + p.kryptoniteMoments
        }
        let mine = try XCTUnwrap(moments("id-owner").first?.callID)
        for (call, purpose) in [("c1", CallForget.Purpose.delete), (mine, .move(gone: [], went: nil))] {
            XCTAssertTrue((moments("id-sam") + moments("id-owner")).contains { $0.callID == call }, call)
            let actions = CallForget.Actions(coach: { _ in }, stopShares: { _ in }, backup: { _ in true }, removeFolder: { _ in true })
            let done = try await CallForget.run(.coach, callID: call, purpose: purpose, paths: paths, library: VoiceLibrary(directory: paths.voices),
                                                ownerName: PersonPageWorld.owner, actions: actions, now: now)
            XCTAssertTrue(done)
            XCTAssertFalse((moments("id-sam") + moments("id-owner")).contains { $0.callID == call }, call)
        }
        XCTAssertEqual(persona("id-sam")?.portrait?.dials.count, 5, "a dial stays, with a proof fewer")
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Baseline Keeper", "the words stay")
    }

    // MARK: The gates

    func testACallThatStartsStopsTheRunBeforeTheNextRequest() async throws {
        try giveLouARead()
        let live = Flag()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        // The call starts while Sam's request is out.
        stub.during = { n in if n == 2 { live.on = true } }
        var out = await run(stub, live: live)
        XCTAssertEqual(stub.users.count, 2, "the owner's and Sam's: Lou's is not sent")
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual(out.people, 1, "the answer that came back is saved")
        XCTAssertNil(persona("id-lou")?.portrait)

        // A run that starts during a call sends nothing.
        let none = PortraitStubModel([PersonPortraitWriterTests.good])
        out = await run(none, live: live)
        XCTAssertTrue(none.users.isEmpty)
        XCTAssertEqual(out.stopped, "a call")

        // The call ended: Lou's turn.
        live.on = false
        out = await run(stub)
        XCTAssertEqual(stub.users.count, 3)
        XCTAssertNotNil(persona("id-lou")?.portrait)
    }

    func testTheSwitchOffSendsNothing() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub, on: false)
        XCTAssertTrue(stub.users.isEmpty)
        XCTAssertEqual(out.stopped, "the coach is off")
    }

    func testAnOwnerWhoKeepsNoReadGetsNoDials() async throws {
        try PeopleStore(directory: paths.people).replaceAll(world.people.map { var p = $0; if p.isOwner { p.doNotProfile = true }; return p })
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        _ = await run(stub)
        XCTAssertTrue(stub.ownerRequests.isEmpty)
        XCTAssertEqual(stub.personRequests.count, 1)
    }

    func testTheLogLinesHoldNoNameAndNoWordOfAnError() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub)
        let line = try XCTUnwrap(out.line)
        for name in ["Sam", "Carter", "Avery", "Baseline"] { XCTAssertFalse(line.contains(name)) }
        // An error's own text can hold the words of a reply or a path: the log gets its kind.
        let error = SummaryError.http(500, "Sam Carter said: the baseline, in /Users/avery/Mossad")
        XCTAssertTrue("\(error)".contains("Sam Carter"), "the error's text holds the name")
        for line in [PersonPortraitRun.failureLine(error, owner: false), PersonPortraitRun.failureLine(error, owner: true)] {
            for word in ["Sam", "Carter", "baseline", "avery", "/Users"] { XCTAssertFalse(line.contains(word), line) }
            XCTAssertTrue(line.hasSuffix("HTTP 500"), line)
        }
    }

    // MARK: What a run reads, and when

    func testARunWithNothingDueReadsNoMeeting() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let first = Flag()
        _ = await run(stub, live: first)
        XCTAssertEqual(first.loads, 1, "one read of the meetings for a run with requests")
        let second = Flag()
        let out = await run(stub, live: second)
        XCTAssertEqual(out.due, 0)
        XCTAssertEqual(second.loads, 0)
        XCTAssertEqual(stub.users.count, 2)
    }

    func testTheOwnersDialsWaitForAPersonWithAReadThatShows() async throws {
        let read = world.samRead
        // Sam's read is of an older style: it shows nowhere.
        try changeRead { $0?.style = 2 }
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let flag = Flag()
        var out = await run(stub, live: flag)
        XCTAssertTrue(stub.users.isEmpty, "no person's dots: the owner's ring would show nowhere")
        XCTAssertNil(out.line)
        XCTAssertEqual(flag.loads, 0)
        XCTAssertNil(ledger)

        // A person who keeps no read is no reason either.
        try changeRead { $0 = read }
        try PeopleStore(directory: paths.people).replaceAll(world.people.map { var p = $0; if p.id.rawValue == "id-sam" { p.doNotProfile = true }; return p })
        out = await run(stub)
        XCTAssertTrue(stub.users.isEmpty)

        try PeopleStore(directory: paths.people).replaceAll(world.people)
        out = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 1)
        XCTAssertTrue(out.owner)
    }

    func testTheOwnersRequestIsNotSentToAModelOfSmallContext() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub, small: true)
        XCTAssertTrue(stub.ownerRequests.isEmpty, "a pack of 400,000 characters does not fit")
        XCTAssertEqual(stub.personRequests.count, 1, "a person's request is small")
        XCTAssertEqual([out.failed, out.people], [0, 1])
        XCTAssertFalse(out.owner)
        XCTAssertNil(ledger?.owner, "no try, so no failure that waits")
        XCTAssertFalse(PersonPortraitRun.ownerFits(llm: SmallModel(inner: stub), service: .claude))
        XCTAssertFalse(PersonPortraitRun.ownerFits(llm: stub, service: .local))
        XCTAssertTrue(PersonPortraitRun.ownerFits(llm: stub, service: .claude))
    }

    func testACallThatLeftBeforeAPersonsRequestGivesItNoProofLine() async throws {
        try giveTheOwnerDials()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let flag = Flag()
        let dir = paths.callDirectory("c1")
        // The second ask is the one before Sam's request: the meetings were read before it.
        flag.atAsk = { n in if n == 2 { try? FileManager.default.removeItem(at: dir) } }
        let out = await run(stub, live: flag)
        XCTAssertEqual(flag.loads, 1)
        XCTAssertEqual(out.people, 1)
        let request = try XCTUnwrap(stub.personRequests.first)
        XCTAssertTrue(request.contains("P1 said: \u{201C}"), "the other calls still give their lines")
        XCTAssertFalse(request.contains("What does that compare with?"), "a line of the call that left")
        XCTAssertFalse(request.contains("all I needed"), request)
        let portrait = try XCTUnwrap(persona("id-sam")?.portrait)
        let moments = portrait.dials.flatMap(\.moments) + portrait.chips.flatMap(\.moments) + portrait.superpowerMoments + portrait.kryptoniteMoments
        XCTAssertFalse(moments.contains { $0.callID == "c1" })
    }

    func testTheRunUsesThePagesRuleForASharedName() async throws {
        try giveTheOwnerDials()
        try giveLouARead()
        // A second live Lou Park, who keeps no read: the page of the first one shows no read.
        var twin = PersonPageWorld.person("id-lou2", "Lou Park")
        twin.doNotProfile = true
        try PeopleStore(directory: paths.people).replaceAll(world.people + [twin])
        XCTAssertTrue(saved.sharedName("Lou Park"))
        XCTAssertTrue(saved.sharedName("Lee Park"))
        XCTAssertFalse(saved.sharedName("Sam Carter"))
        XCTAssertEqual(ChatTools.sharedName("Lou Park", in: world.people + [twin]), saved.sharedName("Lou Park"), "one rule")
        let page = world.tools(records: world.records, people: world.people + [twin]).personPage("id-lou", calendar: PersonPageWorld.calendar)
        XCTAssertNil(page?.read)
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub)
        XCTAssertEqual(out.due, 1, "Sam alone")
        XCTAssertEqual(stub.personRequests.count, 1)
        XCTAssertNil(persona("id-lou")?.portrait)
        // A person with the owner's name.
        let named = CoachPeople(people: world.people + [PersonPageWorld.person("id-twin", PersonPageWorld.owner)])
        XCTAssertTrue(named.sharedName(PersonPageWorld.owner))
    }

    func testAReadWithNoWordsSendsNoRequest() async throws {
        try giveTheOwnerDials()
        try changeRead { $0 = PersonBrief(headline: "", sections: [PersonBrief.Section(title: "How Sam thinks", points: [PersonBrief.Point(text: " ", moments: [])])],
                                          calls: 6, updated: self.now) }
        XCTAssertEqual(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief?.shows(ofOwner: false), true)
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub)
        XCTAssertTrue(stub.users.isEmpty)
        XCTAssertEqual(out.due, 0)
    }

    func testAPersonaFileOfALaterBuildSendsNoRequest() async throws {
        try giveTheOwnerDials()
        let url = store.directory.appendingPathComponent("id-sam.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["version"] = Persona.currentVersion + 1
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertFalse(store.canSave("id-sam"))
        XCTAssertTrue(store.canSave("id-lou"), "no file, or a file of this build")
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub)
        XCTAssertTrue(stub.users.isEmpty, "the answer could not be saved")
        XCTAssertEqual([out.due, out.failed], [0, 0])
        XCTAssertNil(ledger?.people["id-sam"])
    }

    func testACallBeforeTheSecondRequestOfARefusedAnswerStopsTheRun() async throws {
        try giveTheOwnerDials()
        let bad = PersonPortraitWriterTests.good.merging(["line": "P1 worries about her family."]) { _, new in new }
        let stub = PortraitStubModel([bad, PersonPortraitWriterTests.good])
        let live = Flag(), spent = Flag()
        stub.during = { n in
            spent.dollars += 0.02
            if n == 1 { live.on = true }
        }
        var out = await run(stub, live: live, spent: spent)
        XCTAssertEqual(stub.personRequests.count, 1, "no second request during a call")
        XCTAssertEqual(out.stopped, "a call")
        XCTAssertEqual([out.requests, out.people, out.refused, out.notSaved, out.failed], [1, 0, 0, 1, 0])
        XCTAssertNil(persona("id-sam")?.portrait, "nothing is settled on half an answer")
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Auditor")
        XCTAssertEqual(try XCTUnwrap(ledger).spent(now: now), 0.02, accuracy: 0.000_01, "the request is counted for the cap")
        XCTAssertNil(ledger?.people["id-sam"], "no failure: the next run asks again")

        live.on = false
        out = await run(stub, live: live, spent: spent)
        XCTAssertEqual(out.people, 1)
        XCTAssertEqual(persona("id-sam")?.archetype?.name, "The Baseline Keeper")
    }

    func testAPersonWhoIsGoneForGoodLeavesNoLineInThePortraitsLedger() throws {
        var reads = PersonReadLedger.load(from: paths.coach)
        var own = PersonPortraitLedger()
        own.people["id-sam"] = PersonPortraitLedger.Try(date: now, failures: 2, readUpdated: now)
        own.people["id-lou"] = PersonPortraitLedger.Try(date: now, failures: 1, readUpdated: now)
        reads.portraits = own
        reads.people["id-lou"] = PersonReadLedger.Entry(date: now, calls: 6, result: .written)
        reads.save(to: paths.coach)
        // Sam has no line of the reads; Lou has both.
        PersonReadLedger.forget(person: "id-sam", in: paths.coach)
        XCTAssertNil(ledger?.people["id-sam"])
        XCTAssertNotNil(ledger?.people["id-lou"])
        PersonReadLedger.forget(person: "id-lou", in: paths.coach)
        XCTAssertNil(PersonReadLedger.load(from: paths.coach).people["id-lou"])
        XCTAssertNil(ledger, "the last line went: no empty part stays in the file")
    }
}
