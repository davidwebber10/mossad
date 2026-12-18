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
                     spent: Flag = Flag()) async -> PersonPortraitRun.Outcome {
        let clock = clock!
        return await PersonPortraitRun.run(llm: stub, paths: paths, owner: PersonPageWorld.owner, model: model ?? self.model, service: service, now: { clock.now },
                                           calendar: PersonPageWorld.calendar, spent: { _ in spent.dollars }, isLive: { live.on }, isOn: { on })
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

    func testTheOwnersDialsAreWrittenAgainAfter14DaysAnd5Calls() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        _ = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 1)
        clock.now = now.addingTimeInterval(15 * 86_400)
        _ = await run(stub)
        XCTAssertEqual(stub.ownerRequests.count, 1, "no call written since")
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
            XCTAssertEqual(stub.users.count, 2, "\(name): the counts are the only limit")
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

    func testADeleteAMoveAndACutTakeACallsMomentsOutOfThePortraits() async throws {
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

    func testTheLogLineHoldsNoName() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await run(stub)
        let line = try XCTUnwrap(out.line)
        for name in ["Sam", "Carter", "Avery", "Baseline"] { XCTAssertFalse(line.contains(name)) }
    }
}
