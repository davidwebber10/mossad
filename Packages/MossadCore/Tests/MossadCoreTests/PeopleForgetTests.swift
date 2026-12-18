import XCTest
@testable import MossadCore

/// What goes with a meeting and with a person: the moments the persona step kept, the small talk, and the proof of
/// a read's points. And who never gets an older read of another person.
final class PeopleForgetTests: XCTestCase {
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private let t0 = Date(timeIntervalSince1970: 1_793_520_000)
    private let sam = Person(displayName: "Sam Carter", isOwner: false, origin: .voiceNaming, at: Date(timeIntervalSince1970: 1_793_000_000))
    private let avery = Person(displayName: "Avery Webb", isOwner: true, origin: .voiceNaming, at: Date(timeIntervalSince1970: 1_793_000_000))
    private var saved: CoachPeople { CoachPeople(people: [avery, sam]) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("people-forget-\(UUID().uuidString)")
        try paths.ensureDirectories()
        try PeopleStore(directory: paths.people).replaceAll([avery, sam])
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func pointer(_ r: CallRecord, _ line: Int = 1) -> PersonaPointer { PersonaPointer(callID: r.id, utterance: r.utterances[line]) }

    /// A read of Sam whose points stand on moments of two meetings, with the persona step's moments and one small
    /// talk line of each.
    private func fill(_ gone: CallRecord, _ stays: CallRecord) throws {
        let id = sam.id.rawValue
        var persona = Persona(person: id, updated: t0)
        for r in [gone, stays] {
            persona.evidence.append(PersonaEvidence(callID: r.id, date: r.start, pointer: pointer(r), dimension: "order", value: "answer_first", strength: .clear,
                                                    setting: .oneOnOne, series: "s"))
        }
        try PersonaStore(paths: paths).save(persona)
        try SmallTalkStore(paths: paths).add([gone, stays].map {
            SmallTalkFact(person: id, callID: $0.id, date: $0.start, pointer: pointer($0), text: "Sam keeps bees in \($0.id).", kind: $0.id == gone.id ? .pet : .hobby)
        })
        var first = PersonBrief.Point(text: "Sam decides after the earlier case.", moments: [pointer(gone), pointer(stays)])
        first.calls = 2
        var second = PersonBrief.Point(text: "A short yes from Sam is not a yes.", moments: [pointer(stays)])
        second.calls = 1
        var brief = PersonBrief(headline: "Sam weighs the downside first.", sections: [PersonBrief.Section(title: "How Sam thinks", points: [first, second])],
                                calls: 6, updated: t0)
        brief.headlineMoments = [pointer(gone), pointer(stays)]
        var profile = CoachProfile()
        profile.setBrief(brief, for: "Sam Carter", people: saved)
        try profile.save(to: paths.coach)
    }

    private func check(after gone: CallRecord, stays: CallRecord, _ what: String) throws {
        let id = sam.id.rawValue
        XCTAssertEqual(try XCTUnwrap(PersonaStore(paths: paths).load(id)).evidence.map(\.callID), [stays.id], what)
        XCTAssertEqual(SmallTalkStore(paths: paths).facts(of: id).map(\.callID), [stays.id], what)
        let brief = try XCTUnwrap(CoachProfile.load(from: paths.coach).note(on: "Sam Carter", people: saved)?.value.brief)
        XCTAssertEqual(brief.headlineMoments, [pointer(stays)], what)
        XCTAssertEqual(brief.sections.first?.points.map { $0.moments ?? [] }, [[pointer(stays)], [pointer(stays)]], what)
        XCTAssertEqual(brief.sections.first?.points.map(\.calls), [1, 1], "\(what): a point stands on one call fewer")
        XCTAssertEqual(brief.sections.first?.points.map(\.text), ["Sam decides after the earlier case.", "A short yes from Sam is not a yes."], "\(what): the words stay")
    }

    func testADeletedMeetingTakesItsMomentsItsSmallTalkAndTheProofOfARead() async throws {
        let gone = try writtenCall(in: paths, id: "20261101-100000"), stays = try writtenCall(in: paths, id: "20261102-100000")
        try fill(gone, stays)
        let actions = CallForget.Actions.files(paths: paths, removeFolder: { _ in true })
        // Twice: a removal that stopped runs its step again.
        for _ in 0..<2 {
            let done = try await CallForget.run(.coach, callID: gone.id, purpose: .delete, paths: paths, library: VoiceLibrary(directory: paths.voices),
                                                ownerName: "Avery Webb", actions: actions, now: t0)
            XCTAssertTrue(done)
            try check(after: gone, stays: stays, "a Delete")
        }
    }

    func testAMeetingThatMovesTakesItsMomentsItsSmallTalkAndTheProofOfARead() async throws {
        let gone = try writtenCall(in: paths, id: "20261101-100000"), stays = try writtenCall(in: paths, id: "20261102-100000")
        try fill(gone, stays)
        let actions = CallForget.Actions.files(paths: paths, removeFolder: { _ in true })
        let done = try await CallForget.run(.coach, callID: gone.id, purpose: .move(gone: [], went: nil), paths: paths, library: VoiceLibrary(directory: paths.voices),
                                            ownerName: "Avery Webb", actions: actions, now: t0)
        XCTAssertTrue(done)
        try check(after: gone, stays: stays, "a move")
        // A copy from another device still has the proof: each merge takes it out again.
        var old = CoachProfile()
        var point = PersonBrief.Point(text: "Sam decides after the earlier case.", moments: [pointer(gone), pointer(stays)])
        point.calls = 2
        old.setBrief(PersonBrief(headline: "H", sections: [PersonBrief.Section(title: "How Sam thinks", points: [point])], calls: 6, updated: t0), for: "Sam Carter",
                     people: saved)
        let merged = try CoachProfile.load(from: paths.coach).merged(with: old, takeCoaching: true)
        XCTAssertEqual(merged.note(on: "Sam Carter", people: saved)?.value.brief?.sections.first?.points.first?.moments, [pointer(stays)])
    }

    func testADiscardedCallInAWorkerTakesTheProofOfARead() throws {
        let gone = try writtenCall(in: paths, id: "20261101-100000"), stays = try writtenCall(in: paths, id: "20261102-100000")
        try fill(gone, stays)
        ProfileWorker.forget(gone, paths: paths, archive: nil)
        try check(after: gone, stays: stays, "a discarded call")
    }

    func testAPersonWhoGoesWithAMoveTakesTheirSmallTalkInAWorker() throws {
        let r = try writtenCall(in: paths)
        try fill(r, try writtenCall(in: paths, id: "20261102-100000"))
        var ledger = PersonReadLedger()
        ledger.people = [sam.id.rawValue: PersonReadLedger.Entry(date: t0, calls: 6, result: .written), "other": PersonReadLedger.Entry(date: t0, calls: 5, result: .tooFew)]
        ledger.save(to: paths.coach)
        ProfileWorker.forgetPerson(sam.id.rawValue, paths: paths)
        XCTAssertNil(try PersonaStore(paths: paths).load(sam.id.rawValue))
        XCTAssertTrue(SmallTalkStore(paths: paths).people().isEmpty)
        XCTAssertEqual(Array(PersonReadLedger.load(from: paths.coach).people.keys), ["other"], "the ledger of the reads keeps no line of them")
    }

    // MARK: An older read of another person

    private func older(_ name: String) -> CoachProfile {
        var p = CoachProfile()
        p.people[name] = CoachPerson(note: "", calls: 3, lastSeen: t0)
        p.people[name]?.brief = PersonBrief(headline: "Bring a clear recommendation.", sections: [], calls: 3, updated: t0, style: 2)
        return p
    }

    func testThePrepPageNeverTakesAnOlderReadOfAPerson() {
        var profile = older("Sam Carter")
        XCTAssertNil(PrepCoach(people: ["Sam Carter"], profile: profile, saved: saved).people.first?.brief)
        XCTAssertNil(PrepCoach(people: ["Sam Carter"], coach: profile.people).people.first?.brief)
        profile.people["Sam Carter"]?.note = "Sam asks for numbers."
        XCTAssertEqual(PrepCoach(people: ["Sam Carter"], profile: profile, saved: saved).people.map(\.note), ["Sam asks for numbers."], "the note stays")
        XCTAssertNil(PrepCoach(people: ["Sam Carter"], profile: profile, saved: saved).people.first?.headline)
        profile.people["Sam Carter"]?.brief = PersonBrief(headline: "Sam weighs the downside first.", sections: [], calls: 6, updated: t0)
        XCTAssertEqual(PrepCoach(people: ["Sam Carter"], profile: profile, saved: saved).people.first?.headline, "Sam weighs the downside first.")
    }

    func testTheSyncNeverSendsAnOlderReadOfAPersonWhenOnlyTheSettingsNameTheOwner() async throws {
        // No people store, so no note has an id and nobody is the owner by the store: only the name in Settings says
        // who "you" is.
        try FileManager.default.removeItem(at: paths.people)
        var profile = older("Sam Carter")
        profile.people["Avery Webb"] = CoachPerson(note: "", calls: 3, lastSeen: t0)
        profile.people["Avery Webb"]?.brief = PersonBrief(headline: "Avery opens with the path.", sections: [], calls: 3, updated: t0, style: 2)
        try profile.save(to: paths.coach)
        let store = MemoryStore()
        _ = try await CloudSync(paths: paths, store: store).pushShared(owner: "Avery Webb")
        let sent = try await sentProfile(store)
        XCTAssertNil(sent.people["Sam Carter"]?.brief, "an older read of another person never leaves the Mac")
        XCTAssertEqual(sent.people["Avery Webb"]?.brief?.headline, "Avery opens with the path.", "the owner's own read goes")
    }

    func testAnOlderReadStaysHiddenWhenAnotherPersonKeepsNoRead() {
        // One person with "Keep a read" off must not bring the older reads of everybody else back.
        var lee = Person(displayName: "Lee Park", isOwner: false, origin: .voiceNaming, at: t0)
        lee.doNotProfile = true
        let people = CoachPeople(people: [avery, sam, lee])
        var profile = older("Sam Carter")
        profile.people["Lee Park"] = CoachPerson(note: "Lee asks for the plan.", calls: 2, lastSeen: t0)
        let shown = profile.withoutCoachData(on: people, owner: "Avery Webb")
        XCTAssertNil(shown.people["Lee Park"], "nothing of a person who keeps no read")
        XCTAssertNotNil(shown.people["Sam Carter"])
        XCTAssertNil(shown.people["Sam Carter"]?.brief, "an older read of another person stays hidden")
    }

    private func sentProfile(_ store: MemoryStore) async throws -> CoachProfile {
        let sent = await store.entries[CloudSync.profileName]?.data["data"]
        return try JSONDecoder.callRecord.decode(CoachProfile.self, from: XCTUnwrap(sent))
    }

    func testTheToolsNeverGiveAnOlderReadOfAPersonWhenOnlyTheSettingsNameTheOwner() throws {
        try FileManager.default.removeItem(at: paths.people)
        try older("Sam Carter").save(to: paths.coach)
        let tools = ChatTools(records: [], owner: "Avery Webb", paths: paths, people: [], settings: ToolSettings(), now: t0)
        XCTAssertNil(tools.shownProfile.people["Sam Carter"]?.brief)
    }
}
