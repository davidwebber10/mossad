import XCTest
@testable import MossadCore

/// A run of the reads can take minutes: it reads the people and the meetings again before each person and before
/// each save, so a person who went away or keeps no read is not asked, and a meeting that left is not sent.
final class PersonReadDuringRunTests: XCTestCase {
    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let fable = "claude-fable-5-2"

    override func setUpWithError() throws {
        root = tempDirectory()
    }

    /// Counts the run's looks at the call, and does one thing at a look: 1 is the start of the run, 2 the first person.
    private final class Looks: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var at: [Int: () -> Void] = [:]
        func look() {
            let k = lock.withLock { n += 1; return n }
            at[k]?()
        }
    }

    /// One request at a time, and no watch: these tests go by the order of the run's looks at the call. A person
    /// who went away while three requests were out is in `PersonReadParallelTests`.
    private func run(_ model: ReadStubModel, looks: Looks = Looks()) async -> PersonReadRun.Outcome {
        let time = now
        return await PersonReadRun.run(llm: model, paths: paths, owner: ReadFixture.owner, model: fable, service: .claude, width: 1, watch: nil,
                                       now: { time }, spent: { _ in 0 }, isLive: { looks.look(); return false })
    }

    private func approve() {
        var ledger = PersonReadLedger.load(from: paths.coach)
        ledger.approval = PersonReadLedger.Approval(date: now, model: fable, cap: 100, people: nil)
        ledger.save(to: paths.coach)
    }

    /// Sam and Kit Moss, each over the bar.
    private func two() throws -> ReadFixture {
        var f = ReadFixture.samOverTheBar()
        f.more = [ReadFixture.person("Kit Moss")]
        for i in 0..<6 { f.keep(f.usual("k\(i)", daysAgo: Double(10 + i * 7), with: "Kit Moss", title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: f.more[0]) }
        try f.write(to: paths)
        approve()
        return f
    }

    /// What request `i` sent, or nothing when it did not go.
    private func sent(_ model: ReadStubModel, _ i: Int) -> String { model.requests.indices.contains(i) ? model.requests[i].user : "" }

    private func people() -> [Person] { PeopleStore.peek(in: paths.people) ?? [] }
    private func change(_ edit: (inout [Person]) -> Void) {
        var list = people()
        edit(&list)
        try! PeopleStore(directory: paths.people).replaceAll(list)
    }
    /// The two people over the bar who have no read yet.
    private func unread() -> [Person] {
        let memory = CoachProfile.peek(in: paths.coach), saved = CoachPeople.read(paths: paths)
        return people().filter { ["Sam Carter", "Kit Moss"].contains($0.displayName) && $0.isLive && memory.note(on: $0.displayName, people: saved)?.value.brief == nil }
    }
    private func brief(of name: String) -> PersonBrief? {
        CoachProfile.peek(in: paths.coach).note(on: name, people: CoachPeople.read(paths: paths))?.value.brief
    }

    // MARK: The rule

    func testWhoIsStillASubject() {
        let f = ReadFixture.samOverTheBar()
        let start = f.saved
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: start), .reads)
        var off = f
        off.sam.doNotProfile = true
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: off.saved), .noRead)
        var deleted = f
        deleted.sam.deleted = now
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: deleted.saved), .gone)
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: CoachPeople(people: [f.avery, f.ana])), .gone, "no record of them")
        var merged = f
        merged.sam.mergedInto = f.ana.id
        merged.ana.mergedFrom = [f.sam.id]
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: merged.saved), .gone, "the person who took them in gets the read, at the next run")
        // Unknown is not false: a people store that does not read now says nothing about the person.
        XCTAssertEqual(PersonReadRun.subject(f.samID, start: start, now: .none), .unknown)
        XCTAssertEqual(PersonReadRun.subject("Sam Carter", start: .none, now: .none), .reads, "a Mac with no people store goes by names, as before")
    }

    // MARK: Before each person

    func testAPersonWhoKeepsNoReadSinceTheStartOfTheRunIsNotAsked() async throws {
        _ = try two()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft()), looks = Looks()
        // Before the second person: the one with no read yet is switched off.
        looks.at[3] = { [self] in
            let ids = Set(unread().map(\.id))
            XCTAssertEqual(ids.count, 1, "the first person has a read")
            change { list in for i in list.indices where ids.contains(list[i].id) { list[i].doNotProfile = true } }
        }
        let out = await run(model, looks: looks)
        XCTAssertEqual(model.requests.count, 1, "no request about a person who keeps no read now")
        XCTAssertEqual(out.written, 1)
        XCTAssertEqual(out.tried, 1)
        XCTAssertEqual(PersonReadLedger.load(from: paths.coach).people.count, 1, "nothing is noted of the person who was passed over")
        XCTAssertEqual(out.decision, .done, "nobody waits for a first read any more")
        XCTAssertTrue(PersonReadLedger.load(from: paths.coach).firstRoundDone)
    }

    func testAPersonWhoIsGoneSinceTheStartOfTheRunIsNotAsked() async throws {
        _ = try two()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft()), looks = Looks()
        looks.at[3] = { [self] in
            let ids = Set(unread().map(\.id))
            change { list in for i in list.indices where ids.contains(list[i].id) { list[i].deleted = now } }
        }
        let out = await run(model, looks: looks)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(out.written, 1)
    }

    func testThePeopleThatCannotBeReadEndTheRun() async throws {
        _ = try two()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft()), looks = Looks()
        looks.at[3] = { [self] in try! Data("not json".utf8).write(to: paths.people.appendingPathComponent(PeopleStore.fileName)) }
        let out = await run(model, looks: looks)
        XCTAssertEqual(model.requests.count, 1, "who keeps a read is not known: nobody more is asked")
        XCTAssertEqual(out.stopped, "the people could not be read")
    }

    func testAMeetingThatLeftSinceTheStartOfTheRunIsNotInThePack() async throws {
        var f = ReadFixture.samOverTheBar()
        f.keep(f.usual("zebra", daysAgo: 3, subject: "the zebra carrier"))
        f.keep(f.usual("okapi", daysAgo: 4, subject: "the okapi carrier"))
        try f.write(to: paths)
        approve()
        // Without a change, both are sent.
        let whole = ReadStubModel(writer: PersonReadWriterTests.draft())
        _ = await run(whole)
        XCTAssertTrue(sent(whole, 0).contains("zebra") && sent(whole, 0).contains("okapi"))

        // Again from the start: before the person, one meeting is deleted and one is marked for another profile.
        root = tempDirectory()
        try f.write(to: paths)
        approve()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft()), looks = Looks()
        looks.at[2] = { [self] in
            try! FileManager.default.removeItem(at: paths.callDirectory("zebra"))
            var r = try! CallRecord.load(from: paths.callDirectory("okapi"))
            r.moveTo = "work"
            try! r.save(to: paths.callDirectory("okapi"))
        }
        let out = await run(model, looks: looks)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertFalse(sent(model, 0).contains("zebra"), "a meeting that was deleted is not sent")
        XCTAssertFalse(sent(model, 0).contains("okapi"), "a meeting that waits for a move is not sent")
        XCTAssertTrue(sent(model, 0).contains("subject 3"), "the meetings that are here are")
        XCTAssertEqual(out.written, 1)
    }

    func testWhatTheOwnerSaidSinceTheStartOfTheRunIsInThePack() async throws {
        let f = ReadFixture.samOverTheBar()
        try f.write(to: paths)
        approve()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft()), looks = Looks()
        looks.at[2] = { [self] in
            var memory = CoachProfile()
            memory.readRejections = [ReadRejection(text: "Sam counts the pallets twice before a yes.", person: f.samID, name: "Sam Carter", date: now)]
            try! memory.save(to: paths.coach)
        }
        _ = await run(model, looks: looks)
        XCTAssertTrue(sent(model, 0).contains("counts the pallets twice"), "a \"Not right\" of a minute ago is told to the writer")
    }

    func testThePackLeavesOutTheMeetingsThatAreGone() throws {
        var f = ReadFixture.samOverTheBar()
        f.keep(f.usual("zebra", daysAgo: 3, subject: "the zebra carrier"))
        let all = try XCTUnwrap(PersonReadEvidence.build(person: f.samID, context: f.context(), profile: CoachProfile()))
        let less = try XCTUnwrap(PersonReadEvidence.build(person: f.samID, context: f.context(), profile: CoachProfile(), gone: ["zebra"]))
        XCTAssertEqual(all.conversations.count, 7)
        XCTAssertEqual(less.conversations.map(\.call.id).sorted(), ["s0", "s1", "s2", "s3", "s4", "s5"])
        XCTAssertFalse(less.table.values.contains { $0.pointer.callID == "zebra" })
        XCTAssertEqual(less.habits.first?.calls, 6, "a habit counts only the meetings that are here")
        XCTAssertNil(PersonReadEvidence.build(person: f.samID, context: f.context(), profile: CoachProfile(), gone: Set(f.records.map(\.id))))
        XCTAssertEqual(Set(f.context().readCalls(of: f.samID)), Set(f.records.map(\.id)))
    }

    // MARK: Before the save

    func testAReadOfAPersonWhoSwitchedOffDuringTheRequestIsNotSaved() async throws {
        try ReadFixture.samOverTheBar().write(to: paths)
        approve()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.onRequest = { [self] _ in change { list in for i in list.indices where list[i].displayName == "Sam Carter" { list[i].doNotProfile = true } } }
        let out = await run(model)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(out.written, 0)
        XCTAssertEqual(out.notSaved, 1)
        XCTAssertEqual(out.failed, 0, "no failure of the provider")
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
        let ledger = PersonReadLedger.load(from: paths.coach)
        XCTAssertNil(ledger.people.values.first, "nothing is noted of the person: with the switch on again they are due")
        XCTAssertEqual(ledger.firstPeople, 1, "the request was sent and counts")
    }

    func testAReadOfAPersonWhoWentAwayDuringTheRequestIsNotSaved() async throws {
        try ReadFixture.samOverTheBar().write(to: paths)
        approve()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.onRequest = { [self] _ in change { list in list.removeAll { $0.displayName == "Sam Carter" } } }
        let out = await run(model)
        XCTAssertEqual(out.written, 0)
        XCTAssertEqual(out.notSaved, 1)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
    }

    func testAReadFromAMeetingThatLeftDuringTheRequestIsNotSavedAndThePersonStaysDue() async throws {
        var f = ReadFixture.samOverTheBar()
        f.keep(f.usual("zebra", daysAgo: 3, subject: "the zebra carrier"))
        try f.write(to: paths)
        approve()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.onRequest = { [self] n in if n == 1 { try! FileManager.default.removeItem(at: paths.callDirectory("zebra")) } }
        var out = await run(model)
        XCTAssertEqual(out.written, 0, "the read was written from words that are gone")
        XCTAssertEqual(out.notSaved, 1)
        XCTAssertNil(brief(of: "Sam Carter"))
        // The next run writes it from what is here.
        out = await run(model)
        XCTAssertEqual(out.written, 1)
        XCTAssertFalse(sent(model, 1).contains("zebra"))
        XCTAssertNotNil(brief(of: "Sam Carter"))
    }

    func testARunWithNoChangeSavesAsBefore() async throws {
        _ = try two()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        let out = await run(model)
        XCTAssertEqual(out.written, 2)
        XCTAssertEqual(out.notSaved, 0)
        XCTAssertNil(out.stopped)
        XCTAssertNotNil(brief(of: "Sam Carter"))
        XCTAssertNotNil(brief(of: "Kit Moss"))
    }
}
