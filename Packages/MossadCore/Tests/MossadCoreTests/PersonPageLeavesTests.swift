import XCTest
@testable import MossadCore

/// What may leave the page's files: a read of another person in an older style goes by no path, and nothing of
/// the page's new parts goes to the server, the phone, or the digest.
final class PersonPageLeavesTests: XCTestCase {
    private var world: PersonPageWorld!

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func words(_ payload: SharedPayload) -> String { String(decoding: payload.data, as: UTF8.self) }

    private func digest(personas: Bool = true) throws -> String {
        try XCTUnwrap(ServerDigest.parts(world.tools(personas: personas), personasInMCP: personas)).map(words).joined(separator: "\n")
    }

    func testAReadOfAnotherPersonInAnOlderStyleLeavesByNoPath() throws {
        let memory = try CoachProfile.load(from: world.paths.coach)
        XCTAssertTrue(words(.profile(memory)).contains("Ana OLDER READ"), "the file still has it")
        let tools = world.tools()

        XCTAssertFalse(tools.run("read_person", input: ["person": "id-ana"]).contains("OLDER READ"))
        XCTAssertFalse(tools.run("people", input: [:]).contains("OLDER READ"))
        // The chat's own memory is this text too.
        XCTAssertFalse(tools.run("coach_profile", input: [:]).contains("OLDER READ"))
        XCTAssertNil(tools.shownProfile.people["Ana Ruiz"]?.brief)
        XCTAssertNotNil(tools.shownProfile.people["Ana Ruiz"], "the note and its calls stay")

        // The prep page's input and the prep tool.
        let invite = CalendarEventInfo(title: "Review", start: PersonPageWorld.now.addingTimeInterval(3600), end: PersonPageWorld.now.addingTimeInterval(5400),
                                       attendees: ["Ana Ruiz", "Sam Carter"], text: "https://meet.google.com/abc-defg-hij", isAllDay: false)
        try CalendarSnapshot([invite], saved: PersonPageWorld.now).save(to: world.paths.calendar)
        let prep = tools.prepText([:], now: PersonPageWorld.now)
        XCTAssertTrue(prep.contains("Review") && prep.contains("Sam Carter"), prep)
        XCTAssertFalse(prep.contains("OLDER READ"), prep)
        let input = PrepCoach(people: ["Ana Ruiz", "Sam Carter"], profile: tools.shownProfile, saved: tools.coachPeople)
        XCTAssertNil(input.people.first { $0.name == "Ana Ruiz" }?.brief)
        XCTAssertEqual(input.people.first { $0.name == "Sam Carter" }?.brief?.style, PersonBrief.currentStyle, "the read of now stays")

        // The prep page's maker itself, with the memory as the app holds it.
        let meeting = UpcomingMeeting(title: "Review", start: invite.start, end: invite.end, attendees: invite.attendees, platform: .meet,
                                      link: URL(string: "https://meet.google.com/abc-defg-hij"))
        let page = MeetingPrep(meeting: meeting, owner: PersonPageWorld.owner, records: world.records, facts: nil, commitments: nil,
                               people: tools.fullDirectory, now: PersonPageWorld.now, memory: memory, saved: tools.coachPeople)
        XCTAssertEqual(page.coach.people.map(\.name).sorted(), ["Ana Ruiz", "Sam Carter"])
        XCTAssertNil(page.coach.people.first { $0.name == "Ana Ruiz" }?.brief)
        XCTAssertNotNil(page.coach.people.first { $0.name == "Sam Carter" }?.brief)

        XCTAssertFalse(try digest().contains("OLDER READ"))

        // What the sync sends, with and without the owner's name: the people file says who the owner is.
        for sent in [SharedPayload.profile(memory, people: world.people), .profile(memory, people: world.people, owner: PersonPageWorld.owner)] {
            XCTAssertFalse(words(sent).contains("OLDER READ"))
            XCTAssertTrue(words(sent).contains("Avery works best from a short written plan."), "the owner's own read stays what it is")
            XCTAssertTrue(words(sent).contains("Sam trusts a claim only after she sees"), "the read of now goes as before")
        }
    }

    // MARK: The reads of people off

    func testWithTheReadsOffNoReadOfAnotherPersonLeavesOrShows() throws {
        var memory = try CoachProfile.load(from: world.paths.coach)
        memory.readRejections = [ReadRejection(text: "Sam REJECTED LINE", person: "id-sam", name: "Sam Carter", date: PersonPageWorld.now)]
        let saved = CoachPeople(people: world.people)
        let sam = "Sam trusts a claim only after she sees", mine = "Avery works best from a short written plan."

        // With the reads on, the view is the one of before.
        XCTAssertEqual(memory.withoutCoachData(on: saved, owner: PersonPageWorld.owner, reads: true), memory.withoutCoachData(on: saved, owner: PersonPageWorld.owner))
        XCTAssertTrue(words(.profile(memory, people: world.people, owner: PersonPageWorld.owner, reads: true)).contains(sam))

        // What the sync sends, with and without the owner's name.
        for sent in [SharedPayload.profile(memory, people: world.people, reads: false), .profile(memory, people: world.people, owner: PersonPageWorld.owner, reads: false)] {
            XCTAssertFalse(words(sent).contains(sam), "no read of another person leaves the Mac")
            XCTAssertFalse(words(sent).contains("OLDER READ"))
            XCTAssertFalse(words(sent).contains("REJECTED LINE"), "a sentence of a read that the owner called not right is a part of the read")
            XCTAssertTrue(words(sent).contains(mine), "the owner's own read stays what it is")
        }

        // What the app's pages read.
        let view = memory.withoutCoachData(on: saved, owner: PersonPageWorld.owner, reads: false)
        XCTAssertNil(view.people["Sam Carter"]?.brief)
        XCTAssertNil(view.people["Ana Ruiz"]?.brief)
        XCTAssertNotNil(view.people["Sam Carter"], "the note and its calls stay")
        XCTAssertEqual(view.people[PersonPageWorld.owner]?.brief?.headline, mine)
        XCTAssertNil(view.readRejections)
        XCTAssertEqual(view.facts, memory.withoutCoachData(on: saved, owner: PersonPageWorld.owner).facts, "only the reads go")

        // The prep page: its input, and its maker with the memory as the app holds it.
        XCTAssertNotNil(PrepCoach(people: ["Sam Carter"], profile: memory, saved: saved).people.first?.brief, "with the reads on it shows")
        XCTAssertNil(PrepCoach(people: ["Ana Ruiz", "Sam Carter"], profile: view, saved: saved).people.first { $0.name == "Sam Carter" }?.brief)
        let start = PersonPageWorld.now.addingTimeInterval(3600)
        let meeting = UpcomingMeeting(title: "Review", start: start, end: start.addingTimeInterval(1800), attendees: ["Ana Ruiz", "Sam Carter"], platform: .meet,
                                      link: URL(string: "https://meet.google.com/abc-defg-hij"))
        let page = MeetingPrep(meeting: meeting, owner: PersonPageWorld.owner, records: world.records, facts: nil, commitments: nil,
                               people: world.tools().fullDirectory, now: PersonPageWorld.now, memory: view, saved: saved)
        XCTAssertTrue(page.coach.people.allSatisfy { $0.brief == nil })

        // Off hides and stops sending: the memory keeps it all.
        XCTAssertNotNil(memory.people["Sam Carter"]?.brief)
        XCTAssertEqual(memory.readRejections?.count, 1)
        XCTAssertEqual(try CoachProfile.load(from: world.paths.coach).people["Sam Carter"]?.brief?.style, PersonBrief.currentStyle)
    }

    func testWithNoOwnerKnownAReadWithNoPersonMayBeTheOwnersAndStays() {
        // Unknown is not false: no people store and no name in Settings.
        var memory = CoachProfile()
        memory.people["Avery Webb"] = CoachPerson(note: "", calls: 3, lastSeen: PersonPageWorld.now)
        memory.people["Avery Webb"]?.brief = PersonBrief(headline: "Avery opens with the path.", sections: [], calls: 3, updated: PersonPageWorld.now, style: 2)
        XCTAssertNotNil(memory.withoutCoachData(on: .none, reads: false).people["Avery Webb"]?.brief)
        XCTAssertNil(memory.withoutCoachData(on: .none, owner: "Lee Park", reads: false).people["Avery Webb"]?.brief, "the owner is known, and it is not them")
    }

    func testTheSyncPassOfAProfileWithTheReadsOffSendsNoReadOfAnotherPerson() async throws {
        func sent(reads: Bool) async throws -> CoachProfile {
            let store = MemoryStore()
            var inputs = SyncPass.Inputs(main: CloudSync(paths: world.paths, store: store), mirror: nil, serverIsMain: false, place: "iCloud", connection: nil,
                                         owner: PersonPageWorld.owner, personasInMCP: false, personas: nil, calling: false, callStarted: { false },
                                         keptDigest: nil, makeDigest: nil)
            inputs.reads = reads
            try? FileManager.default.removeItem(at: world.paths.sync)
            try world.paths.ensureDirectories()
            let result = await SyncPass.run(inputs)
            XCTAssertNil(result.failure)
            let data = await store.entries.values.first { $0.record.type == CloudSync.profileType }?.data["data"]
            return try JSONDecoder.callRecord.decode(CoachProfile.self, from: try XCTUnwrap(data))
        }
        let on = try await sent(reads: true), off = try await sent(reads: false)
        XCTAssertEqual(on.people["Sam Carter"]?.brief?.style, PersonBrief.currentStyle)
        XCTAssertNil(off.people["Sam Carter"]?.brief)
        XCTAssertNotNil(off.people[PersonPageWorld.owner]?.brief)
    }

    func testAWorkerSendsWithTheReadsSwitchOfItsProfile() {
        let stores = ServiceSettings.SyncStores(main: nil, mirror: nil, mainKey: nil, place: "iCloud", serverIsMain: false)
        func inputs(_ reads: Bool) -> SyncPass.Inputs {
            ProfileWorker.syncInputs(main: nil, mirror: nil, stores: stores, server: nil, owner: PersonPageWorld.owner, personasHere: true, reads: reads,
                                     calling: false, callStarted: { false }, kept: nil, makeDigest: nil)
        }
        XCTAssertFalse(inputs(false).reads)
        XCTAssertTrue(inputs(true).reads)
        // The switch is the reads of people, with the coach on.
        let d = UserDefaults(suiteName: "reads-switch-\(UUID().uuidString)")!
        XCTAssertFalse(ServiceSettings.read(d, fullUserName: "Avery Webb").personasOn, "the coach is off by default")
        d.set(true, forKey: "coachEnabled")
        XCTAssertTrue(ServiceSettings.read(d, fullUserName: "Avery Webb").personasOn)
        d.set(false, forKey: "personaEnabled")
        XCTAssertFalse(ServiceSettings.read(d, fullUserName: "Avery Webb").personasOn)
    }

    func testNothingOfTheNewPartsGoesToTheServerThePhoneOrTheDigest() throws {
        let tools = world.tools()
        let page = try XCTUnwrap(tools.personPage("id-sam"))
        XCTAssertNotNil(page.archetype)
        XCTAssertFalse(page.smallTalk.isEmpty || page.phrases.isEmpty || page.dials.isEmpty || page.pairs.isEmpty)

        let reads = PersonaReads.all(paths: world.paths, saved: tools.coachPeople, answers: [])
        XCTAssertNotNil(reads["id-sam"], "the copy for the phone has the person")
        let sent = [words(.personas(SyncedPersonas(Array(reads.values)))), words(.people(world.people)), try digest()].joined(separator: "\n")

        var never = ["The Auditor", "Finds the weak number", "A number that you cannot source", "archetype", "superpower", "kryptonite",
                     "smallTalk", "askAbout", "Puglia", "cup final", "new house", "Otto", "Theo",
                     "phrases", "what's the ask", "show me the delta", "long story short",
                     "headlineMoments", "restsOn", "readNeeds", "dials", "pulse", "longestGap"]
        never += page.pairs.flatMap { [$0.text, $0.tip] }
        // The read of now is in neither: it goes only inside the coach's memory, as the read did before.
        never += ["Sam trusts a claim only after she sees", "Do you want the detail?"]
        for text in never { XCTAssertFalse(sent.localizedCaseInsensitiveContains(text), text) }
    }

    /// The one path on which the read of now leaves the Mac: `CloudSync.pushShared` sends `SharedPayload.profile`,
    /// the coach's memory, and a person's note in it holds the read. An older reader takes the headline, the
    /// sections, and each point's words, and ignores the rest. A moment there is a pointer: no words of a call.
    func testTheReadInTheCoachsMemoryCarriesPointersAndNoWordsOfACall() throws {
        let memory = try CoachProfile.load(from: world.paths.coach)
        let sent = words(.profile(memory, people: world.people))
        XCTAssertTrue(sent.contains("\"moments\""), "the new optional fields ride along")
        for quote in ["What does that compare with?", "Against which quarter?", "Good, that is all I needed.", "Who pulled this?"] {
            XCTAssertFalse(sent.contains(quote), quote)
        }
        // A reader that knows only the fields of before still reads it.
        struct OldPoint: Decodable { var text: String; var callID: String? }
        struct OldSection: Decodable { var title: String; var points: [OldPoint] }
        struct OldBrief: Decodable { var headline: String; var sections: [OldSection]; var calls: Int }
        struct OldPerson: Decodable { var brief: OldBrief? }
        struct OldMemory: Decodable { var people: [String: OldPerson] }
        let old = try JSONDecoder.callRecord.decode(OldMemory.self, from: SharedPayload.profile(memory, people: world.people).data)
        XCTAssertEqual(old.people["Sam Carter"]?.brief?.sections.count, 5)
        XCTAssertEqual(old.people["Sam Carter"]?.brief?.sections.first?.points.first?.text.hasPrefix("Sam tests a new idea"), true)
    }
}
