import XCTest
@testable import MossadCore

/// One model for the three steps: it says which step asked, by the request's schema, and answers each with nothing
/// to keep, except the read's writer, which answers as `ReadStubModel` does.
final class StepsStubModel: LanguageModel, @unchecked Sendable {
    enum Kind: String { case persona, smallTalk, read, portrait }
    let read = ReadStubModel(writer: PersonReadWriterTests.draft())
    private(set) var kinds: [Kind] = []
    private(set) var purposes: [UsageEvent.Purpose] = []
    /// Called at each request, before its answer.
    var onRequest: (@Sendable () -> Void)?

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        let props = schema["properties"] as? [String: Any] ?? [:]
        purposes.append(purpose)
        onRequest?()
        func empty(_ object: [String: Any]) throws -> Output { try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: object)) }
        if props["evidence"] != nil { kinds.append(.persona); return try empty(["evidence": []]) }
        if props["facts"] != nil { kinds.append(.smallTalk); return try empty(["facts": []]) }
        if props["traits"] != nil { kinds.append(.persona); throw SummaryError.malformed }
        // The portrait of a person, or the owner's dials alone.
        if props["dials"] != nil {
            kinds.append(.portrait)
            return try empty(props["name"] != nil ? PersonPortraitWriterTests.good : ["dials": []])
        }
        kinds.append(.read)
        return try await read.json(system: system, user: user, schema: schema, effort: effort, purpose: purpose, as: Output.self)
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }

    /// The steps in the order they first asked.
    var order: [Kind] { kinds.reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
}

/// The steps after the coach's run: their order, their gates, and what the log gets.
final class PeopleStepsTests: XCTestCase {
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let model = "claude-sonnet-4-5"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("steps-\(UUID().uuidString)")
        try paths.ensureDirectories()
        // Sam's six calls are read. One new call with Ana is not: the persona step has one call to read.
        var f = ReadFixture.samOverTheBar()
        for r in f.records { f.ledger.calls[r.id] = PersonaLedger.stamp(r, saved: f.saved, owner: ReadFixture.owner) }
        f.usual("n1", daysAgo: 2, with: "Ana Ruiz", read: false)
        for r in f.records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(f.people)
        let store = PersonaStore(paths: paths)
        for p in f.personas.values { try store.save(p) }
        f.ledger.save(to: store.directory)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func setup(_ stub: StepsStubModel, runs: Set<Duty> = [.personas, .smallTalk, .reads], on: Bool = true, ready: Bool = true, live: Bool = false,
                       smallTalk: Bool = true, coach: Bool = true) -> PeopleSteps.Setup {
        var s = PeopleSteps.Setup(paths: paths, owner: ReadFixture.owner, runs: { runs.contains($0) }, on: { on }, persona: (stub, model, .claude),
                                  read: coach ? (stub, model, .claude) : nil, usage: UsageLog(directory: paths.usage), personaSince: .distantPast,
                                  referencesReady: ready, smallTalkOn: { smallTalk }, isLive: { live })
        s.now = { ReadFixture.now }
        return s
    }

    private func yes() { PersonReadBacklog.approve(paths: paths, owner: ReadFixture.owner, model: model, service: .claude, now: ReadFixture.now) }

    func testTheStepsRunInTheirOrderOneAfterTheOther() async throws {
        yes()
        let stub = StepsStubModel()
        let out = await PeopleSteps.run(setup(stub))
        XCTAssertEqual(out.ran, [.personas, .smallTalk, .reads])
        XCTAssertEqual(stub.order, [.persona, .smallTalk, .read, .portrait], "\(stub.kinds)")
        XCTAssertEqual(out.persona?.newCalls.calls, 1)
        XCTAssertEqual(out.smallTalk?.requests, 7, "each call of the last 90 days")
        XCTAssertEqual(out.reads?.written, 1)
        XCTAssertTrue(out.changed)
        XCTAssertEqual(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief?.style, 3)
        // The small talk step's requests are the persona step's for the usage log, the read's the coach's.
        XCTAssertEqual(Set(zip(stub.kinds, stub.purposes).filter { $0.0 == .smallTalk }.map(\.1)), [.persona])
        XCTAssertEqual(Set(zip(stub.kinds, stub.purposes).filter { $0.0 == .read }.map(\.1)), [.coach])
        // The portraits follow the reads under the reads' duty: the owner's dials, then the card of the read just written.
        XCTAssertEqual(zip(stub.kinds, stub.purposes).filter { $0.0 == .portrait }.map(\.1), [.coach, .coach])
        XCTAssertEqual(out.portraits?.owner, true)
        XCTAssertEqual(out.portraits?.people, 1)
        let saved = CoachPeople.read(paths: paths)
        let sam = try XCTUnwrap(PersonaStore(paths: paths).persona(of: try XCTUnwrap(saved.id(of: "Sam Carter")), saved: saved))
        XCTAssertEqual(sam.archetype?.fromRead, true)
        XCTAssertEqual(sam.portrait?.readUpdated, CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief?.updated)
    }

    func testTheLogLinesHoldCountsAndNeverAName() async throws {
        yes()
        let out = await PeopleSteps.run(setup(StepsStubModel()))
        XCTAssertEqual(out.lines.count, 3, "the small talk step writes its own line: \(out.lines)")
        XCTAssertEqual(out.lines[2], "Person portrait: 1 due, 2 requests, 1 portraits, 1 archetypes, 0 refused, the owner's dials written, 0 failed, 0 not saved")
        XCTAssertEqual(out.lines[0], "Persona step: 1 new calls, 0 older calls, 2 requests, sentences for 0 people, 0 archetypes")
        XCTAssertEqual(out.lines[1], "Person reads: 1 people tried, 1 written, 0 failed, 1 requests")
        for line in out.lines {
            for word in ["Sam", "Carter", "Avery", "Freight", "Hiring", "earlier case"] { XCTAssertFalse(line.contains(word), line) }
        }
        // Nothing to do: nothing to say.
        let again = await PeopleSteps.run(setup(StepsStubModel()))
        XCTAssertEqual(again.lines, [])
        XCTAssertFalse(again.changed)
    }

    func testNothingRunsWhileACallRecordsOrBeforeTheRecordsHaveTheirPeople() async {
        yes()
        for s in [setup(StepsStubModel(), live: true), setup(StepsStubModel(), ready: false), setup(StepsStubModel(), on: false)] {
            let stub = s.persona!.llm as! StepsStubModel
            let out = await PeopleSteps.run(s)
            XCTAssertEqual(out, PeopleSteps.Outcome())
            XCTAssertTrue(stub.kinds.isEmpty)
        }
    }

    func testARunInWorkStopsWhenTheCoachOrTheReadsGoOff() async {
        yes()
        final class Switch: @unchecked Sendable { var on = true }
        let state = Switch()
        let stub = StepsStubModel()
        // The owner turns the coach off while the first request is on its way.
        stub.onRequest = { state.on = false }
        var s = setup(stub)
        s.on = { state.on }
        let out = await PeopleSteps.run(s)
        XCTAssertEqual(stub.kinds, [.persona], "no request after the switch went off")
        XCTAssertEqual(out.ran, [.personas])
        XCTAssertNil(out.smallTalk)
        XCTAssertNil(out.reads)
    }

    func testTheSwitchesAreReadFromTheSettingsAtEachAsk() throws {
        let made = try MadeUpSuite(self)
        XCTAssertEqual(PeopleSteps.Switches.read(made.defaults), PeopleSteps.Switches(on: false, smallTalk: true), "the coach is off until the owner turns it on")
        made.defaults.set(true, forKey: "coachEnabled")
        XCTAssertEqual(PeopleSteps.Switches.read(made.defaults), PeopleSteps.Switches(on: true, smallTalk: true))
        XCTAssertEqual(PeopleSteps.Switches(ServiceSettings.read(made.defaults, fullUserName: "Avery Webb")), PeopleSteps.Switches(on: true, smallTalk: true))
        made.defaults.set(false, forKey: "personaEnabled")
        made.defaults.set(false, forKey: "rememberSmallTalk")
        XCTAssertEqual(PeopleSteps.Switches.read(made.defaults), PeopleSteps.Switches(on: false, smallTalk: false))
        XCTAssertEqual(PeopleSteps.Switches(ServiceSettings.read(made.defaults, fullUserName: "Avery Webb")), PeopleSteps.Switches(on: false, smallTalk: false))
    }

    func testEachStepRunsOnlyByItsDuty() async {
        yes()
        var stub = StepsStubModel()
        var out = await PeopleSteps.run(setup(stub, runs: [.personas]))
        XCTAssertEqual(out.ran, [.personas])
        XCTAssertEqual(stub.order, [.persona])
        XCTAssertNil(out.smallTalk)
        XCTAssertNil(out.reads)
        stub = StepsStubModel()
        out = await PeopleSteps.run(setup(stub, runs: [.smallTalk, .reads]))
        XCTAssertEqual(out.ran, [.smallTalk, .reads])
        XCTAssertEqual(stub.order, [.smallTalk, .read, .portrait])
        XCTAssertNotNil(out.portraits)
        stub = StepsStubModel()
        out = await PeopleSteps.run(setup(stub, runs: []))
        XCTAssertEqual(out, PeopleSteps.Outcome())
    }

    func testTheSwitchOffSendsNoSmallTalkRequestAndTheOtherStepsGoOn() async {
        yes()
        let stub = StepsStubModel()
        let out = await PeopleSteps.run(setup(stub, smallTalk: false))
        XCTAssertEqual(stub.order, [.persona, .read, .portrait])
        XCTAssertEqual(out.smallTalk?.requests, 0)
        XCTAssertEqual(out.smallTalk?.stopped, "off")
    }

    func testNoSmallTalkStaysOfAPersonWhoseReadWentOffDuringARun() async throws {
        // A request that was on its way when the switch went off can still save a line. The step leaves none.
        var people = try XCTUnwrap(PeopleStore.peek(in: paths.people))
        let i = try XCTUnwrap(people.firstIndex { $0.displayName == "Ana Ruiz" })
        people[i].doNotProfile = true
        try PeopleStore(directory: paths.people).replaceAll(people)
        let ana = people[i].id.rawValue, sam = try XCTUnwrap(people.first { $0.displayName == "Sam Carter" }).id.rawValue
        let store = SmallTalkStore(paths: paths)
        // Of a call the step does not read again.
        try store.add([ana, sam].map {
            SmallTalkFact(person: $0, callID: "old", date: ReadFixture.now, pointer: PersonaPointer(callID: "old", at: 4, line: "0a1b2c3d4e5f"), text: "Keeps bees.", kind: .pet)
        })
        XCTAssertEqual(store.people(), [ana, sam].sorted())
        _ = await PeopleSteps.run(setup(StepsStubModel(), runs: [.smallTalk]))
        XCTAssertEqual(store.people(), [sam])
    }

    func testASmallTalkFileWithNoLivePersonIsRemoved() async throws {
        var people = try XCTUnwrap(PeopleStore.peek(in: paths.people))
        let sam = try XCTUnwrap(people.first { $0.displayName == "Sam Carter" }).id.rawValue
        let ana = try XCTUnwrap(people.firstIndex { $0.displayName == "Ana Ruiz" }), lee = try XCTUnwrap(people.firstIndex { $0.displayName == "Lee Park" })
        // Ana was deleted: the marker stays. Lee took in an older record. One file is of an id that nobody has.
        people[ana].deleted = ReadFixture.now
        var old = ReadFixture.person("Lee P.")
        old.mergedInto = people[lee].id
        people[lee].mergedFrom = [old.id]
        people.append(old)
        try PeopleStore(directory: paths.people).replaceAll(people)
        let store = SmallTalkStore(paths: paths)
        let ids = [sam, people[ana].id.rawValue, people[lee].id.rawValue, old.id.rawValue, "id-of-nobody"]
        try store.add(ids.map {
            SmallTalkFact(person: $0, callID: "old", date: ReadFixture.now, pointer: PersonaPointer(callID: "old", at: 4, line: "0a1b2c3d4e5f"), text: "Keeps bees.", kind: .pet)
        })
        XCTAssertEqual(store.people(), ids.sorted())
        let out = await PeopleSteps.run(setup(StepsStubModel(), runs: [.smallTalk]))
        XCTAssertEqual(store.people(), [sam, people[lee].id.rawValue, old.id.rawValue].sorted(), "the file of a record that a live person took in stays")
        XCTAssertTrue(out.lines.contains("Small talk: 2 files of people who are gone removed"), "\(out.lines)")
    }

    func testNoSmallTalkFileIsRemovedWhenThePeopleCannotBeRead() async throws {
        let store = SmallTalkStore(paths: paths)
        try store.add([SmallTalkFact(person: "id-of-nobody", callID: "old", date: ReadFixture.now, pointer: PersonaPointer(callID: "old", at: 4, line: "0a1b2c3d4e5f"),
                                     text: "Keeps bees.", kind: .pet)])
        // Unknown is not false: a people file that does not read, an empty one, and none.
        XCTAssertEqual(store.removeOrphans(people: nil), 0)
        XCTAssertEqual(store.removeOrphans(people: []), 0)
        XCTAssertEqual(store.people(), ["id-of-nobody"])
        try Data("not json".utf8).write(to: paths.people.appendingPathComponent(PeopleStore.fileName))
        _ = await PeopleSteps.run(setup(StepsStubModel(), runs: [.smallTalk]))
        XCTAssertEqual(store.people(), ["id-of-nobody"])
        try FileManager.default.removeItem(at: paths.people.appendingPathComponent(PeopleStore.fileName))
        _ = await PeopleSteps.run(setup(StepsStubModel(), runs: [.smallTalk]))
        XCTAssertEqual(store.people(), ["id-of-nobody"])
        XCTAssertEqual(store.removeOrphans(people: [ReadFixture.person("Sam Carter")]), 1, "with the people known, it goes")
    }

    func testTheFirstRoundOfTheReadsWaitsForTheYes() async {
        let stub = StepsStubModel()
        let out = await PeopleSteps.run(setup(stub))
        XCTAssertEqual(stub.order, [.persona, .smallTalk], "no request for a read before the owner's yes")
        // Nobody has a read, so no person gets a portrait, and the owner's dials, which show only beside a
        // person's, are not asked for either: nothing of the owner's calls goes before the yes.
        XCTAssertFalse(stub.kinds.contains(.portrait))
        XCTAssertEqual(out.portraits?.due, 0)
        XCTAssertNil(out.portraits?.line)
        guard case .wait(let wait)? = out.reads?.decision else { return XCTFail("\(String(describing: out.reads))") }
        XCTAssertEqual(wait.title, "Read for 1 person")
        XCTAssertNotNil(out.reads?.yesGives)
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief)
        // With no model of the coach's, no read and no estimate.
        let none = await PeopleSteps.run(setup(StepsStubModel(), coach: false))
        XCTAssertNil(none.reads)
        XCTAssertEqual(none.ran, [.personas, .smallTalk])
    }

    func testTheYesIsForTheEstimateOfTheRow() async throws {
        let waits = await PeopleSteps.run(setup(StepsStubModel(), runs: [.reads]))
        let shown = try XCTUnwrap(waits.reads?.offer)
        XCTAssertEqual(shown.dollars, waits.reads?.yesGives)
        XCTAssertTrue(PeopleSteps.approveReads(shown: shown, paths: paths, owner: ReadFixture.owner, model: model, service: .claude, facts: nil, now: ReadFixture.now).saved)
        let approval = PersonReadLedger.load(from: paths.coach).approval
        XCTAssertEqual(approval?.model, model)
        XCTAssertEqual(approval?.cap, shown.dollars)
        let stub = StepsStubModel()
        let out = await PeopleSteps.run(setup(stub, runs: [.reads]))
        XCTAssertEqual(out.reads?.written, 1)
    }

    func testTheFirstRoundSaysHowFarItIs() async {
        final class Steps: @unchecked Sendable { var seen: [PersonReadBacklog.Progress] = [] }
        let steps = Steps()
        var s = setup(StepsStubModel(), runs: [.reads])
        s.readProgress = { steps.seen.append($0) }
        // Before the yes no round runs, so nothing is said.
        _ = await PeopleSteps.run(s)
        XCTAssertEqual(steps.seen, [])
        yes()
        let out = await PeopleSteps.run(s)
        XCTAssertEqual(out.reads?.written, 1)
        XCTAssertEqual(steps.seen, [.init(done: 0, of: 1), .init(done: 1, of: 1)])
    }

    func testAReadIsSavedThroughTheCallersWriter() async {
        yes()
        final class Saved: @unchecked Sendable { var names: [String] = [] }
        let saved = Saved()
        var s = setup(StepsStubModel())
        s.saveRead = { name, _ in saved.names.append(name) }
        let out = await PeopleSteps.run(s)
        XCTAssertEqual(out.reads?.written, 1)
        XCTAssertEqual(saved.names, ["Sam Carter"])
        XCTAssertNil(CoachProfile.peek(in: paths.coach).people["Sam Carter"]?.brief, "the caller's writer is the one writer")
    }

    // MARK: What the archetype gets of the read

    func testTheArchetypeGetsTheHeadlineAndHowTheyThinkOfAReadOfNow() throws {
        let f = ReadFixture()
        let think = PersonBrief.Section(title: "How Sam thinks", points: [PersonBrief.Point(text: "Sam decides after the earlier case.", callID: nil), PersonBrief.Point(text: " ", callID: nil)])
        let engage = PersonBrief.Section(title: "How to engage them", points: [PersonBrief.Point(text: "Bring the earlier case.", callID: nil)])
        var profile = CoachProfile()
        profile.setBrief(PersonBrief(headline: "Sam weighs the downside first.", sections: [engage, think], calls: 6, updated: ReadFixture.now), for: "Sam Carter", people: f.saved)
        XCTAssertEqual(profile.archetypeRead(of: f.samID, saved: f.saved), ["Sam weighs the downside first.", "Sam decides after the earlier case."])
        XCTAssertEqual(profile.archetypeRead(of: f.ana.id.rawValue, saved: f.saved), [], "no read")
        XCTAssertEqual(profile.archetypeRead(of: "nobody", saved: f.saved), [])
        // An older read retold the calls: nothing of it.
        profile.setBrief(PersonBrief(headline: "Bring a clear recommendation.", sections: [think], calls: 3, updated: ReadFixture.now, style: 2), for: "Sam Carter", people: f.saved)
        XCTAssertEqual(profile.archetypeRead(of: f.samID, saved: f.saved), [])
        // A person who keeps no read gives nothing.
        var quiet = ReadFixture()
        quiet.sam.doNotProfile = true
        var kept = CoachProfile()
        kept.setBrief(PersonBrief(headline: "Sam weighs the downside first.", sections: [think], calls: 6, updated: ReadFixture.now), for: "Sam Carter", people: quiet.saved)
        XCTAssertEqual(kept.archetypeRead(of: quiet.samID, saved: quiet.saved), [])
    }

    func testTheStepReadsItFromTheProfilesFiles() throws {
        let f = ReadFixture.samOverTheBar()
        var profile = CoachProfile()
        profile.setBrief(PersonBrief(headline: "Sam weighs the downside first.", sections: [], calls: 6, updated: ReadFixture.now), for: "Sam Carter", people: f.saved)
        try profile.save(to: paths.coach)
        // The fixture's people have new ids: the ones on disk are what the step reads.
        let id = try XCTUnwrap(PeopleStore.peek(in: paths.people)?.first { $0.displayName == "Sam Carter" }?.id.rawValue)
        let read = PeopleSteps.archetypeRead(paths: paths)
        XCTAssertEqual(read(id), ["Sam weighs the downside first."])
        XCTAssertEqual(read("nobody"), [])
    }

    // MARK: The row of Settings > Coach

    func testTheRowSaysHowManyPeopleWhatItCostsAndOffersTheYes() {
        typealias Wait = PersonReadBacklog.Wait
        let yes = Wait.needsYes(people: 4, dollars: 3.2, model: "m1")
        XCTAssertEqual(yes.title, "Reads for 4 people")
        XCTAssertEqual(yes.detail, "About $3.20 with m1, once.")
        XCTAssertEqual(yes.button(yesGives: 4), "Write them, up to $4.00")
        let one = Wait.needsYes(people: 1, dollars: 0.4, model: "m1")
        XCTAssertEqual(one.title, "Read for 1 person")
        XCTAssertEqual(one.button(yesGives: 0.5), "Write it, up to $0.50")
        let free = Wait.free(people: 2, model: "llama")
        XCTAssertEqual(free.detail, "No cost with llama.")
        XCTAssertEqual(free.button(yesGives: nil), "Write them")
        let unknown = Wait.unknownPrice(people: 3, model: "m9")
        XCTAssertEqual(unknown.title, "Reads for 3 people")
        XCTAssertEqual(unknown.detail, "The price of m9 is not known.")
        XCTAssertEqual(unknown.button(yesGives: nil), "Write them", "a yes with no dollars: it is for the row's count of people")
        let cap = Wait.capReached(people: 2, spent: 4, cap: 4)
        XCTAssertEqual(cap.detail, "$4.00 of the $4.00 you agreed to is spent.")
        XCTAssertEqual(cap.button(yesGives: 1.5), "Write them, up to $1.50 more")
        XCTAssertNil(yes.button(yesGives: nil), "a yes with no known amount is not offered")
    }

    func testWhileTheFirstRoundRunsTheRowSaysHowFarItIs() {
        let round = PersonReadBacklog.Progress(done: 3, of: 13)
        XCTAssertEqual(round.title, "Reads for 13 people")
        XCTAssertEqual(round.detail, "The coach is writing them: 3 of 13 done.")
        let one = PersonReadBacklog.Progress(done: 0, of: 1)
        XCTAssertEqual(one.title, "Read for 1 person")
        XCTAssertEqual(one.detail, "The coach is writing it.")
    }

    // MARK: The settings

    func testTheSmallTalkSwitchIsOnUntilTheOwnerTurnsItOff() throws {
        let made = try MadeUpSuite(self)
        XCTAssertEqual(ServiceSettings.rememberSmallTalkKey, "rememberSmallTalk")
        XCTAssertTrue(ServiceSettings.read(made.defaults, fullUserName: "Avery Webb").rememberSmallTalk)
        XCTAssertTrue(ToolSettings.read(made.defaults).smallTalk)
        made.defaults.set(false, forKey: "rememberSmallTalk")
        XCTAssertFalse(ServiceSettings.read(made.defaults, fullUserName: "Avery Webb").rememberSmallTalk)
        XCTAssertFalse(ToolSettings.read(made.defaults).smallTalk)
    }

    func testAppStatusNamesTheSmallTalkSwitchAsItNamesTheReads() {
        func status(_ change: (inout ToolSettings) -> Void) -> String {
            var s = ToolSettings()
            change(&s)
            return ChatTools(records: [], owner: "Avery Webb", paths: paths, people: [], settings: s, now: ReadFixture.now).run("app_status", input: [:])
        }
        XCTAssertTrue(status { $0.coach = true }.contains("small talk remembered: on"))
        XCTAssertTrue(status { $0.coach = true; $0.smallTalk = false }.contains("small talk remembered: off"))
        XCTAssertTrue(status { $0.coach = false }.contains("small talk remembered: off"), "the step runs only with the coach and the reads on")
        XCTAssertTrue(status { $0.coach = true; $0.personaReads = false }.contains("small talk remembered: off"))
    }
}
