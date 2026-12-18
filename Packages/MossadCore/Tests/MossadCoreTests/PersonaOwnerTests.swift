import XCTest
@testable import MossadCore

/// The owner as a subject of the persona step: the owner's moments and evidence in five dimensions, the file under
/// the owner's id, the owner's traits, and every place that must leave the owner out. Stub models only.
final class PersonaOwnerTests: XCTestCase {
    private let t0 = PersonaTraitsTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persona-owner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: Paths(root: root).usage, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func person(_ name: String, owner: Bool = false, doNotProfile: Bool = false) -> Person {
        var p = Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: t0)
        p.doNotProfile = doNotProfile
        return p
    }

    private lazy var avery = person("Avery Webb", owner: true)
    private lazy var sam = person("Sam Carter")
    private lazy var ana = person("Ana Ruiz")

    private static let filler = "We went through the lanes and the carriers and the schedule for the next quarter in some detail today."

    private func call(_ id: String, day: Int, title: String = "Plan review", lines: [(String, String)]) -> CallRecord {
        let start = t0.addingTimeInterval(Double(day) * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.customTitle = title
        let keys = ["Avery Webb": "me:A", "Sam Carter": "them:A", "Ana Ruiz": "them:B"]
        for (who, _) in lines { r.speakerNames[keys[who]!] = who }
        r.utterances = lines.enumerated().map { i, l in
            let key = keys[l.0]!.split(separator: ":")
            return Utterance(track: key[0] == "me" ? .me : .them, speakerLabel: String(key[1]), start: Double(i) * 20, end: Double(i) * 20 + 18, text: l.1)
        }
        return r
    }

    /// Sam asks; the owner answers with a question, a downside, and a decision.
    private func ownerCall(_ id: String = "c1", day: Int = 1, title: String = "Plan review") -> CallRecord {
        call(id, day: day, title: title, lines: [
            ("Sam Carter", "I propose we move the launch to the spring. Can we agree on that today? " + Self.filler),
            ("Avery Webb", "What can go wrong if it slips? Show me the downside first. " + Self.filler),
            ("Sam Carter", "Compared with last year it is a small risk. " + Self.filler),
            ("Avery Webb", "Let's decide it now, go ahead with the spring. " + Self.filler),
            ("Sam Carter", Self.filler),
            ("Avery Webb", Self.filler),
        ])
    }

    private func saved(_ people: [Person]) -> CoachPeople { CoachPeople(people: people) }

    // MARK: Who

    func testTheOwnerIsASubjectOnlyBesideAPersonAndOnlyWithAnOwnerID() {
        XCTAssertEqual(saved([avery, sam]).owner, avery.id.rawValue)
        XCTAssertNil(saved([sam]).owner, "no owner flag: no owner id")

        let r = ownerCall()
        let with = PersonaExtractor.speakers(in: r, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true)
        XCTAssertEqual(with.map(\.handle), ["P1", "Owner"])
        XCTAssertEqual(with.last?.person, avery.id.rawValue)
        XCTAssertEqual(with.last?.keys, ["me:A"])
        XCTAssertEqual(PersonaExtractor.speakers(in: r, saved: saved([avery, sam]), owner: "Avery Webb", excluded: []).map(\.handle), ["P1"], "only when asked")
        XCTAssertEqual(PersonaExtractor.speakers(in: r, saved: saved([sam]), owner: "Avery Webb", excluded: [], withOwner: true).map(\.handle), ["P1"],
                       "no owner id: no owner evidence, and nothing fails")
        var off = avery
        off.doNotProfile = true
        XCTAssertEqual(PersonaExtractor.speakers(in: r, saved: saved([off, sam]), owner: "Avery Webb", excluded: saved([off, sam]).notProfiled, withOwner: true)
            .map(\.handle), ["P1"], "the owner's own switch holds")

        let alone = call("c2", day: 2, lines: [("Avery Webb", [Self.filler, Self.filler, Self.filler].joined(separator: " ")), ("Sam Carter", "Fine.")])
        XCTAssertTrue(PersonaExtractor.speakers(in: alone, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true).isEmpty,
                      "the owner alone gets no request")
        XCTAssertNil(PersonaExtractor.request(for: alone, speakers: [PersonaExtractor.Speaker(person: avery.id.rawValue, name: "Avery Webb", handle: "Owner", keys: ["me:A"])],
                                              owner: "Avery Webb"))
    }

    // MARK: The moments

    func testTheOwnersMomentsArePickedAsAPersonsAfterThePeoples() {
        let r = ownerCall()
        let speakers = PersonaExtractor.speakers(in: r, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true)
        let moments = PersonaExtractor.moments(in: r, speakers: speakers, owner: "Avery Webb")
        let owners = moments.filter { $0.who == "Owner" && !$0.context }.map(\.line)
        XCTAssertTrue(owners.contains(1), "a question after another person's ask")
        XCTAssertTrue(owners.contains(3), "a decision")
        XCTAssertFalse(owners.contains(5), "topic talk")
        XCTAssertTrue(moments.allSatisfy { !$0.text.contains("Avery") && !$0.text.contains("Sam") })
    }

    func testTheOwnerHasTwelveMomentsAtMostAndThePeopleKeepPriorityAtTheLimit() {
        var lines: [(String, String)] = []
        for i in 0..<240 {
            let who = i % 3 == 0 ? "Avery Webb" : (i % 3 == 1 ? "Sam Carter" : "Ana Ruiz")
            lines.append((who, "What if we compare option \(i) before we decide? " + Self.filler))
        }
        let r = call("c1", day: 1, lines: lines)
        let people = saved([avery, sam, ana])
        let without = PersonaExtractor.speakers(in: r, saved: people, owner: "Avery Webb", excluded: [])
        let with = PersonaExtractor.speakers(in: r, saved: people, owner: "Avery Webb", excluded: [], withOwner: true)
        XCTAssertEqual(with.count, without.count + 1)
        let a = PersonaExtractor.moments(in: r, speakers: without, owner: "Avery Webb")
        let b = PersonaExtractor.moments(in: r, speakers: with, owner: "Avery Webb")
        XCTAssertEqual(a.filter { $0.who != "Owner" && !$0.context }.map(\.line), b.filter { $0.who != "Owner" && !$0.context }.map(\.line),
                       "the people's moments are the same: the limit cuts the owner's")
        XCTAssertLessThanOrEqual(b.filter { !$0.context }.count, PersonaExtractor.maxMoments)
        XCTAssertLessThanOrEqual(b.reduce(0) { $0 + $1.text.count + 12 }, PersonaExtractor.maxCharacters)

        // A short call with room: the owner's moments stop at twelve.
        var many: [(String, String)] = []
        for i in 0..<40 { many.append((i % 2 == 0 ? "Sam Carter" : "Avery Webb", i % 2 == 0 ? "Can we do it? Option \(i)." : "Why? Let's decide on \(i).")) }
        many.append(("Sam Carter", [Self.filler, Self.filler, Self.filler].joined(separator: " ")))
        many.append(("Avery Webb", [Self.filler, Self.filler, Self.filler].joined(separator: " ")))
        let short = call("c2", day: 2, lines: many)
        let s = PersonaExtractor.speakers(in: short, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(PersonaExtractor.moments(in: short, speakers: s, owner: "Avery Webb").filter { $0.who == "Owner" && !$0.context }.count, 12)
    }

    // MARK: The request and the check

    func testThePromptAsksForTheOwnerInFiveDimensionsOnlyAndCodeHoldsIt() async throws {
        let r = ownerCall()
        let people = saved([avery, sam])
        let speakers = PersonaExtractor.speakers(in: r, saved: people, owner: "Avery Webb", excluded: [], withOwner: true)
        let item: (Int, String, String, String, String) -> [String: Any] = { line, who, quote, d, v in
            ["line": line, "person": who, "quote": quote, "dimension": d, "value": v, "label": d == "free" ? "Style" : "", "strength": "clear", "role": "decides"]
        }
        let model = PersonaStubModel(evidence: [
            item(1, "Owner", "Show me the downside first", "risk", "downside_first"),
            item(3, "Owner", "Let's decide it now", "decision", "in_the_room"),
            item(1, "Owner", "Show me the downside first", "evidence", "numbers"),
            item(3, "Owner", "Let's decide it now", "free", "quick_call"),
            item(1, "Owner", "Show me the downside first", "trust", "early_notice"),
            item(0, "Owner", "I propose we move the launch", "order", "answer_first"),
            item(0, "P1", "Can we agree on that today?", "decision", "in_the_room"),
        ])
        let result = try await PersonaExtractor(llm: model).extract(r, speakers: speakers, owner: "Avery Webb")
        let mine = result.evidence[avery.id.rawValue] ?? []
        XCTAssertEqual(mine.filter { $0.dimension != "pace" }.map(\.dimension), ["risk", "decision"],
                       "another dimension, a free one, and a line of another person are refused")
        XCTAssertEqual(mine.first?.version, 2)
        XCTAssertEqual(result.ownerProposed, 6)
        XCTAssertEqual(result.ownerKept, 2)
        XCTAssertEqual(result.proposed, 1, "the people's counts stay apart")
        XCTAssertEqual(result.kept, 1)
        let system = try XCTUnwrap(model.systems.first), user = try XCTUnwrap(model.users.first)
        XCTAssertTrue(system.contains("For Owner, give evidence only in the dimensions order, detail, decision, risk, objection"))
        XCTAssertTrue(system.contains("For every other dimension, and for free, give nothing for Owner."))
        XCTAssertTrue(user.hasPrefix("People: P1. Owner too, in order, detail, decision, risk, objection only."))
        XCTAssertFalse((system + user).contains("Avery"))

        let plain = PersonaStubModel(evidence: [item(1, "Owner", "Show me the downside first", "risk", "downside_first")])
        let noOwner = try await PersonaExtractor(llm: plain).extract(r, speakers: speakers.filter { $0.handle != "Owner" }, owner: "Avery Webb")
        XCTAssertNil(noOwner.evidence[avery.id.rawValue])
        XCTAssertTrue(plain.users.first?.hasPrefix("People: P1. Setting") == true, "no owner in the call's line")
    }

    func testTheOwnersPaceComesFromCode() async throws {
        var lines: [(String, String)] = []
        for i in 0..<16 { lines.append(i % 2 == 0 ? ("Sam Carter", "Yes, that works for me here, and I am fine with it.") : ("Avery Webb", Self.filler + " " + Self.filler)) }
        let r = call("c1", day: 1, lines: lines)
        let speakers = PersonaExtractor.speakers(in: r, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true)
        XCTAssertEqual(speakers.count, 2)
        let result = try await PersonaExtractor(llm: PersonaStubModel(evidence: [])).extract(r, speakers: speakers, owner: "Avery Webb")
        XCTAssertEqual(result.evidence[avery.id.rawValue]?.map(\.value), ["long_turns"])
        XCTAssertEqual(result.evidence[sam.id.rawValue]?.map(\.value), ["short_turns"])
    }

    // MARK: The runner and the readers

    private func writePeople(_ people: [Person]) throws {
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll(people)
    }

    private func save(_ r: CallRecord) throws {
        try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
        try r.save(to: paths.callDirectory(r.id))
    }

    private let ownerRisk: [String: Any] = ["line": 1, "person": "Owner", "quote": "Show me the downside first", "dimension": "risk", "value": "downside_first",
                                            "label": "", "strength": "clear", "role": "decides"]
    private let samComparison: [String: Any] = ["line": 2, "person": "P1", "quote": "Compared with last year it is a small risk", "dimension": "evidence",
                                                "value": "comparison", "label": "", "strength": "clear", "role": "decides"]
    private let titles = ["Plan review", "Hiring", "Office move", "Launch", "Budget", "Roadmap"]

    func testTheOwnersEvidenceIsKeptUnderTheOwnersIDAndGoesNowhereButTheOwnersTraits() async throws {
        try writePeople([avery, sam])
        for (i, id) in ["c1", "c2", "c3", "c4", "c5", "c6"].enumerated() { try save(ownerCall(id, day: i * 3 + 1, title: titles[i])) }
        let model = PersonaStubModel(evidence: [ownerRisk, samComparison], traits: [
            ["id": "T1", "statement": "When a proposal has a figure, P1 asks what it compares with.", "so_do_this": "Bring a comparison.", "rating": "high"],
        ])
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { PersonaTraitsTests.t0.addingTimeInterval(30 * 86_400) })
            .run(since: nil, isLive: { false })
        XCTAssertEqual(report.calls, 6)
        XCTAssertEqual(report.requests, 7, "six calls and Sam's sentences: no sentence request for the owner")
        XCTAssertEqual(report.people, 1)
        XCTAssertFalse(model.users.dropFirst(6).joined().contains("Risk: downside first"), "the owner's traits are never sent to the writer")

        let store = PersonaStore(paths: paths)
        XCTAssertEqual(Set(store.people()), [avery.id.rawValue, sam.id.rawValue], "a file under the owner's id")
        let people = CoachPeople.read(paths: paths)
        let mine = PersonaReads.ownerTraits(paths: paths, saved: people, answers: [])
        let risk = try XCTUnwrap(mine.first { $0.dimension == "risk" })
        XCTAssertEqual(risk.value, "downside_first")
        XCTAssertTrue(risk.isShown, "the same show rule, with no sentence")
        XCTAssertNil(risk.text)
        XCTAssertEqual(risk.person, avery.id.rawValue)

        let reads = PersonaReads.all(paths: paths, saved: people, answers: [])
        XCTAssertEqual(Set(reads.keys), [sam.id.rawValue], "no card or read of the owner")
        XCTAssertNil(PersonaReads.one(avery.id.rawValue, paths: paths, saved: people, answers: []))
        XCTAssertFalse(PersonaReads.sources(paths: paths, saved: people, answers: []).contains { $0.person == avery.id.rawValue }, "no findings card")
        XCTAssertFalse(SyncedPersonas(Array(reads.values)).personas.contains { $0.person == avery.id.rawValue }, "nothing to the phone")
        XCTAssertTrue(PersonaReads.traits(of: avery.id.rawValue, paths: paths, saved: people, answers: []).isEmpty, "the owner only through ownerTraits")
        XCTAssertFalse(PersonaReads.traits(of: sam.id.rawValue, paths: paths, saved: people, answers: []).isEmpty)
    }

    func testNoToolReadsTheOwnersFileAlsoWhenItHasSentences() throws {
        try writePeople([avery, sam])
        // A file of the owner as a person's would be, with sentences: no reader may take it for a person's read.
        var mine = Persona(person: avery.id.rawValue, updated: t0)
        mine.evidence = [1, 4, 7, 10, 13, 16].flatMap { [PersonaTraitsTests.moment($0), PersonaTraitsTests.moment($0, "evidence", "comparison")] }
        mine.texts["\(avery.id.rawValue)|order|answer_first|any"] = PersonaText(statement: "Avery asks for the answer first.", soDoThis: "Open with the answer.",
                                                                                rating: .medium, written: t0, calls: 3, counter: 0)
        mine.texts["\(avery.id.rawValue)|evidence|comparison|any"] = PersonaText(statement: "Avery asks what a figure compares with.", soDoThis: "Bring a comparison.",
                                                                                 rating: .medium, written: t0, calls: 3, counter: 0)
        try PersonaStore(paths: paths).save(mine)
        XCTAssertEqual(PersonaTraits.build(mine, answers: []).filter(\.isShown).count, 2, "as a person's file it would show a card")
        try save(ownerCall("c99", day: 0))

        let tools = ChatTools(records: ProcessingQueue(paths: paths).allRecords(), owner: "Avery Webb", paths: paths)
        XCTAssertNil(tools.shownRead(of: avery.id.rawValue))
        XCTAssertTrue(tools.personaReads().isEmpty)
        for text in [tools.run("people", input: [:]), tools.run("read_person", input: ["person": "Avery Webb"]), tools.run("coach_findings", input: [:])] {
            XCTAssertFalse(text.contains("asks for the answer first") || text.contains("How to present to Avery"), "nothing of the owner's habits for a chat or another AI app")
        }
        XCTAssertFalse(tools.findingCards(traits: true).contains { $0.person == avery.id.rawValue })
        let reply = MCPServer(paths: paths, owner: "Avery Webb").handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"people","arguments":{}}}"#) ?? ""
        XCTAssertFalse(reply.contains("asks for the answer first"))
    }

    func testWithNoOwnerIDNoOwnerEvidenceIsKeptAndNothingFails() async throws {
        try writePeople([sam])
        for (i, id) in ["c1", "c2"].enumerated() { try save(ownerCall(id, day: i * 3 + 1, title: titles[i])) }
        let model = PersonaStubModel(evidence: [ownerRisk, samComparison])
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb").run(since: nil, isLive: { false })
        XCTAssertEqual(report.calls, 2)
        XCTAssertNil(report.stopped)
        XCTAssertEqual(PersonaStore(paths: paths).people(), [sam.id.rawValue])
        XCTAssertTrue(PersonaReads.ownerTraits(paths: paths, saved: CoachPeople.read(paths: paths), answers: []).isEmpty)
        XCTAssertFalse(model.users.joined().contains("Owner too"))
    }

    func testACallOfTheOwnerAloneSendsNoRequest() async throws {
        try writePeople([avery, sam])
        try save(call("c1", day: 1, lines: [("Avery Webb", "What if we decide now? " + [Self.filler, Self.filler, Self.filler].joined(separator: " ")), ("Sam Carter", "Fine.")]))
        let model = PersonaStubModel(evidence: [ownerRisk])
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb").run(since: nil, isLive: { false })
        XCTAssertEqual(report.calls, 1, "read, so it is not due again")
        XCTAssertEqual(report.requests, 0)
        XCTAssertTrue(PersonaStore(paths: paths).people().isEmpty)
        let e = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { _, _ in 0 })
        XCTAssertEqual(e.requests, 0)
    }

    func testTheOwnersMomentsAloneSendNoRequest() async throws {
        try writePeople([avery, sam])
        // Sam talks about the topic only: no moment of a person, so no request, also when the owner has moments.
        let talk = Array(repeating: Self.filler, count: 4).joined(separator: " ")
        let r = call("c1", day: 1, lines: [("Sam Carter", talk), ("Avery Webb", "What if we decide now? " + talk)])
        let speakers = PersonaExtractor.speakers(in: r, saved: saved([avery, sam]), owner: "Avery Webb", excluded: [], withOwner: true)
        XCTAssertEqual(speakers.map(\.handle), ["P1", "Owner"])
        XCTAssertNil(PersonaExtractor.request(for: r, speakers: speakers, owner: "Avery Webb"), "the request's cost stays tied to a person's read")
        try save(r)
        let model = PersonaStubModel(evidence: [ownerRisk])
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb").run(since: nil, isLive: { false })
        XCTAssertEqual(report.calls, 1)
        XCTAssertEqual(report.requests, 0)
        XCTAssertTrue(model.users.isEmpty)
        XCTAssertEqual(PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { _, _ in 0 }).requests, 0)
    }

    func testACallReadAgainWithTheNewPromptReplacesItsOwnEvidenceAndOnlyThat() async throws {
        try writePeople([avery, sam])
        let r = ownerCall()
        try save(r)
        // The files of the build before: Sam's evidence of this call and of another call, both of prompt 1.
        let store = PersonaStore(paths: paths)
        var old = Persona(person: sam.id.rawValue, updated: t0)
        old.evidence = [
            PersonaEvidence(callID: "c1", date: r.start, pointer: PersonaPointer(callID: "c1", at: 0, line: "x"), dimension: "order", value: "answer_first",
                            strength: .clear, setting: .oneOnOne, series: "plan review", version: 1),
            PersonaEvidence(callID: "c0", date: t0, pointer: PersonaPointer(callID: "c0", at: 0, line: "y"), dimension: "detail", value: "big_picture",
                            strength: .clear, setting: .oneOnOne, series: "hiring", version: 1),
        ]
        try store.save(old)
        var ledger = PersonaLedger()
        let people = CoachPeople.read(paths: paths)
        ledger.calls["c1"] = PersonaLedger.stamp(r, saved: people, owner: "Avery Webb").replacingOccurrences(of: "v2|", with: "v1|")
        ledger.save(to: store.directory)

        let report = await PersonaRunner(paths: paths, llm: PersonaStubModel(evidence: [ownerRisk, samComparison]), owner: "Avery Webb").run(since: nil, isLive: { false })
        XCTAssertEqual(report.calls, 1, "the call of prompt 1 is due again")
        let now = try XCTUnwrap(store.load(sam.id.rawValue))
        XCTAssertEqual(now.evidence.filter { $0.callID == "c1" && $0.dimension != "pace" }.map(\.value), ["comparison"], "the evidence of prompt 1 goes with the read again")
        XCTAssertTrue(now.evidence.filter { $0.callID == "c1" }.allSatisfy { $0.version == 2 })
        XCTAssertEqual(now.evidence.filter { $0.callID == "c0" }.map(\.version), [1], "a call that was not read again keeps its evidence")
        XCTAssertTrue(PersonaLedger.load(from: store.directory).isRead(r, saved: people, owner: "Avery Webb"))
    }

    // MARK: The prompt's version

    func testVersionTwoMakesEachCallDueAgainAsAnOlderCall() throws {
        XCTAssertEqual(PersonaExtractor.promptVersion, 2)
        let people = saved([avery, sam])
        let r = ownerCall()
        XCTAssertTrue(PersonaLedger.stamp(r, saved: people, owner: "Avery Webb").hasPrefix("v2|"))
        var ledger = PersonaLedger()
        ledger.calls[r.id] = PersonaLedger.stamp(r, saved: people, owner: "Avery Webb").replacingOccurrences(of: "v2|", with: "v1|")
        XCTAssertFalse(ledger.isRead(r, saved: people, owner: "Avery Webb"))
        let now = r.end.addingTimeInterval(3600)
        let split = PersonaBacklog.split([r], ledger: ledger, since: r.start.addingTimeInterval(-86_400), saved: people, owner: "Avery Webb", now: now)
        XCTAssertTrue(split.new.isEmpty, "a call read before the update is never a new call, also when it is a day old")
        XCTAssertEqual(split.older.map(\.id), [r.id])
    }

    func testTheFillOfVersionOneIsNoStartAndItsYesNoYesForVersionTwo() throws {
        // A budget file of the build before: started, with a yes, and no prompt version.
        let old = #"{"spends": [], "started": true, "startedModel": "m", "approval": {"date": "2027-01-15T00:00:00Z", "model": "m", "cap": 4}}"#
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: root.appendingPathComponent(PersonaBudget.fileName))
        var b = PersonaBudget.load(from: root)
        XCTAssertTrue(b.started)
        let now = t0
        XCTAssertNil(b.approval(for: "m", now: now), "a yes of the first fill is no yes for the read again")
        XCTAssertEqual(b.decide(backlog: 300, estimate: 3, priceKnown: true, free: false, model: "m", referencesReady: true, now: now),
                       .wait(.overEstimate(calls: 300, dollars: 3)), "the older calls wait for the owner's yes with the estimate")
        XCTAssertEqual(b.decide(backlog: 30, estimate: 0.4, priceKnown: true, free: false, model: "m", referencesReady: true, now: now),
                       .read(dollars: 1, calls: nil), "within the budget of 30 days, as the first fill")
        b.approve(model: "m", estimate: 3, priceKnown: true, backlog: 300, now: now)
        XCTAssertEqual(b.decide(backlog: 300, estimate: 3, priceKnown: true, free: false, model: "m", referencesReady: true, now: now), .read(dollars: 3.75, calls: nil))
        var started = PersonaBudget()
        started.record(dollars: 0.1, calls: 5, model: "m", now: now)
        XCTAssertEqual(started.decide(backlog: 300, estimate: 3, priceKnown: true, free: false, model: "m", referencesReady: true, now: now),
                       .read(dollars: 0.9, calls: nil), "a start of this version goes on")
        let words = try XCTUnwrap(PersonaBudget.Wait.overEstimate(calls: 300, dollars: 3).text)
        XCTAssertFalse(words.lowercased().contains("first"))
    }

    // MARK: The traits

    func testTheOwnersTraitsNeedNoSentenceAndAPersonsStillDo() {
        var p = Persona(person: "o", updated: t0)
        p.evidence = [1, 4, 7, 10, 13, 16].map { PersonaTraitsTests.moment($0, "risk", "downside_first") }
        let person = PersonaTraits.build(p, answers: []).first
        XCTAssertEqual(person?.state, .candidate, "a person's trait needs a sentence to show")
        let owner = PersonaTraits.build(p, answers: [], needsText: false).first
        XCTAssertEqual(owner?.state, .shown)
        XCTAssertEqual(owner?.confidence, person?.confidence, "the same number")
        var one = Persona(person: "o", updated: t0)
        one.evidence = [PersonaTraitsTests.moment(1, "risk", "downside_first")]
        XCTAssertFalse(PersonaTraits.build(one, answers: [], needsText: false).contains(where: \.isShown), "one call never shows")
    }
}
