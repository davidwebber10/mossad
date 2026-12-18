import XCTest
@testable import MossadCore

/// The word check's repair: a topic is a tag only, the limits have slack over what the prompt asks, and a sentence
/// that an older check refused is due again at once.
final class PersonaWordRepairTests: XCTestCase {
    private let t0 = PersonaTraitsTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persona-words-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: A topic is a tag

    /// 100 made-up titles of the kind a calendar has: between them they hold most plain words of a workplace.
    private static let titles: [String] = {
        let starts = ["New", "Revised", "Quarterly", "Urgent", "Final", "Draft", "Open", "Shared", "First", "Joint"]
        let middles = ["plan replaces forecast", "pricing proposal asks", "budget figure compares", "launch schedule moves", "hiring options named",
                       "contract terms checked", "roadmap steps owned", "returns process changes", "warehouse numbers explained", "vendor answers wanted"]
        return starts.flatMap { s in middles.map { "\(s) \($0)" } }
    }()

    private func records(tags: [String]) -> [CallRecord] {
        Self.titles.enumerated().map { i, title in
            let start = t0.addingTimeInterval(Double(i) * 86_400)
            var r = CallRecord(id: "c\(i)", platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
            r.customTitle = title
            r.topics = [SummaryTopic(title: "What the new plan replaces and when", summary: "Sam asks what it replaces.")]
            r.tags = i % 2 == 0 ? tags : []
            return r
        }
    }

    func testAHundredTitlesRefuseNoPlainSentenceAndATagStillDoes() {
        XCTAssertEqual(Self.titles.count, 100)
        XCTAssertEqual(Set(Self.titles).count, 100)
        let terms = PersonaWords.topicTerms(records(tags: ["Freight", "Databricks migration", "Planning"]))
        XCTAssertEqual(terms, ["freight", "databricks", "migration", "planning"], "the words of the tags, and nothing of a title or a topic title")
        let act = "Say what the new plan replaces before the figure."
        XCTAssertEqual(PersonaWords.problems(statement: "When a plan is new, Sam asks what it replaces.", soDoThis: act, topicTerms: terms, person: "Sam"), [])
        XCTAssertEqual(PersonaWords.problems(statement: "Sam asks what the proposal compares with before a decision.", soDoThis: act, topicTerms: terms, person: "Sam"), [])
        XCTAssertEqual(PersonaWords.problems(statement: "Sam asks about freight before a yes.", soDoThis: act, topicTerms: terms, person: "Sam"), ["topic: freight"])
        XCTAssertEqual(PersonaWords.problems(statement: "Sam asks who owns each step.", soDoThis: "Name the owner of the migration first.", topicTerms: terms, person: "Sam"),
                       ["topic: migration"], "in the advice too")
        XCTAssertEqual(PersonaWords.problems(statement: "Sam asks for the planning steps first.", soDoThis: act, topicTerms: terms, person: "Sam"), [],
                       "a common word is no topic, also as a tag")
        XCTAssertTrue(PersonaWords.topicTerms(records(tags: [])).isEmpty, "no tag, no topic")
    }

    func testTheExtractorStillRefusesAFreeLabelWithAWordOfTheCallsTitle() {
        var r = records(tags: ["Freight"])[0]
        r.customTitle = "Carrier lanes"
        XCTAssertEqual(PersonaWords.callTerms([r]).intersection(["carrier", "lanes", "freight", "replaces"]), Set(["carrier", "lanes", "freight", "replaces"]),
                       "the title, the tags, and the topic titles: how habits are found does not change")
    }

    // MARK: The limits

    func testTheCheckAllowsMoreThanThePromptAsksFor() {
        func words(_ n: Int, _ word: String) -> String { Array(repeating: word, count: n).joined(separator: " ") }
        XCTAssertEqual(PersonaWords.statementWords, 26)
        XCTAssertEqual(PersonaWords.soDoThisWords, 22)
        XCTAssertEqual(PersonaWords.problems(statement: words(26, "asks"), soDoThis: words(22, "bring")), [])
        XCTAssertEqual(PersonaWords.problems(statement: words(27, "asks"), soDoThis: words(22, "bring")), ["long"])
        XCTAssertEqual(PersonaWords.problems(statement: words(26, "asks"), soDoThis: words(23, "bring")), ["so do this"])
        let system = PersonaWriter.system
        XCTAssertTrue(system.contains("one sentence of 22 words at most"), "the model aims under the limit")
        XCTAssertTrue(system.contains("18 words at most"))
        XCTAssertFalse(system.contains("20 words") || system.contains("16 words"))
        XCTAssertLessThan(PersonaWriter.statementAim, PersonaWords.statementWords)
        XCTAssertLessThan(PersonaWriter.soDoThisAim, PersonaWords.soDoThisWords)
    }

    // MARK: An older check's refusal

    private func trait(_ text: PersonaText?, days: [Int] = [1, 4]) -> PersonaTrait {
        PersonaTrait(id: "p|order|answer_first|any", person: "p", dimension: "order", value: "answer_first", condition: nil, support: days.map { PersonaTraitsTests.moment($0) },
                     counter: [], supportDays: Double(days.count), counterDays: 0, text: text, answer: nil, confidence: 0.4, state: .candidate)
    }

    func testASentenceThatAnOlderCheckRefusedIsDueAtOnceAndOneThatPassedStays() throws {
        var refused = PersonaText(statement: "", soDoThis: "", rating: .medium, written: t0, calls: 2, counter: 0)
        refused.refused = ["topic: plan"]
        XCTAssertNil(refused.check, "a text of before has no check version")
        XCTAssertTrue(PersonaWriter.needsText(trait(refused)), "no new call needed")
        refused.check = PersonaWords.checkVersion
        XCTAssertFalse(PersonaWriter.needsText(trait(refused)), "this check refused it: at the person's next call, as before")
        XCTAssertTrue(PersonaWriter.needsText(trait(refused, days: [1, 4, 7])))
        refused.check = PersonaWords.checkVersion - 1
        XCTAssertTrue(PersonaWriter.needsText(trait(refused)))

        let passed = PersonaText(statement: "Sam asks for the answer first.", soDoThis: "Open with the answer.", rating: .medium, written: t0, calls: 2, counter: 0)
        XCTAssertNil(passed.check)
        XCTAssertFalse(PersonaWriter.needsText(trait(passed)), "a sentence that passed stays")

        // Additive: a file of before reads with no version, and the version is kept through a save.
        let old = #"{"statement":"","soDoThis":"","rating":"medium","written":"2027-01-15T00:00:00Z","calls":2,"counter":0,"refused":["topic: plan"]}"#
        XCTAssertNil(try JSONDecoder.coach.decode(PersonaText.self, from: Data(old.utf8)).check)
        XCTAssertEqual(try JSONDecoder.coach.decode(PersonaText.self, from: JSONEncoder.coach.encode(refused)), refused)
        XCTAssertGreaterThanOrEqual(PersonaWords.checkVersion, 2)
    }

    func testTheWriterMarksEachTextWithTheCheckOfNow() async throws {
        let model = PersonaStubModel(evidence: [], traits: [
            ["id": "T1", "statement": "When a proposal has a number, P1 asks what it compares with.", "so_do_this": "Bring a comparison.", "rating": "high"],
            ["id": "T2", "statement": "P1 is anxious about a plan.", "so_do_this": "Calm P1.", "rating": "low"],
        ])
        var p = Persona(person: "p", updated: t0)
        p.evidence = [1, 4].map { PersonaTraitsTests.moment($0, "evidence", "comparison") } + [2, 5].map { PersonaTraitsTests.moment($0, "risk", "downside_first") }
        let texts = try await PersonaWriter(llm: model).write(PersonaTraits.build(p, answers: []), first: "Sam", line: { _ in ("Compared with what?", nil) }, notTrue: [],
                                                              topicTerms: [], names: [], now: t0, retry: false)
        XCTAssertEqual(texts.count, 2)
        let passed = try XCTUnwrap(texts.values.first { $0.refused == nil })
        let refused = try XCTUnwrap(texts.values.first { $0.refused != nil })
        XCTAssertEqual(passed.check, PersonaWords.checkVersion)
        XCTAssertEqual(refused.check, PersonaWords.checkVersion, "a refused one too, so it waits for the next call")
    }

    func testTheRunWritesAgainWhatTheOldCheckRefusedWithNoNewCall() async throws {
        let avery = Person(displayName: "Avery Webb", isOwner: true, origin: .voiceNaming, at: t0)
        let sam = Person(displayName: "Sam Carter", origin: .voiceNaming, at: t0)
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll([avery, sam])
        let store = PersonaStore(paths: paths)
        let id = "\(sam.id.rawValue)|order|answer_first|any"
        var p = Persona(person: sam.id.rawValue, updated: t0)
        p.evidence = [1, 4, 7].map { PersonaTraitsTests.moment($0) }
        var refused = PersonaText(statement: "", soDoThis: "", rating: .medium, written: t0, calls: 3, counter: 0)
        refused.refused = ["topic: plan", "long"]
        p.texts[id] = refused
        try store.save(p)
        let model = PersonaStubModel(evidence: [], traits: [
            ["id": "T1", "statement": "When a plan is new, P1 asks what it replaces and who owns each step before any other question comes up in the room.", "so_do_this": "Say what it replaces.",
             "rating": "high"],
        ])
        let now = t0.addingTimeInterval(40 * 86_400)
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { now }).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(report.people, 1, "due at once: the person has no new call")
        let text = try XCTUnwrap(try store.load(sam.id.rawValue)?.texts[id])
        XCTAssertEqual(text.statement, "When a plan is new, Sam asks what it replaces and who owns each step before any other question comes up in the room.")
        XCTAssertEqual(text.statement.split(separator: " ").count, 24, "longer than the old limit of 20 words")
        XCTAssertNil(text.refused)
        XCTAssertEqual(text.check, PersonaWords.checkVersion)
        let again = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { now.addingTimeInterval(30 * 3600) }).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0, "once")
    }

    // MARK: The estimate

    private func call(_ id: String, day: Int) throws {
        let start = t0.addingTimeInterval(Double(day) * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
        let filler = "We went through the lanes and the carriers and the schedule for the next quarter in some detail today."
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 5, text: "I propose we move the launch."),
                        Utterance(track: .them, speakerLabel: "A", start: 6, end: 30, text: "Compared with what? " + Array(repeating: filler, count: 4).joined(separator: " "))]
        try FileManager.default.createDirectory(at: paths.callDirectory(id), withIntermediateDirectories: true)
        try r.save(to: paths.callDirectory(id))
    }

    func testTheEstimateCountsOneSentenceRequestForEachPersonWithASentenceOfAnOlderCheck() throws {
        let avery = Person(displayName: "Avery Webb", isOwner: true, origin: .voiceNaming, at: t0)
        let sam = Person(displayName: "Sam Carter", origin: .voiceNaming, at: t0)
        let ana = Person(displayName: "Ana Ruiz", origin: .voiceNaming, at: t0)
        var lee = Person(displayName: "Lee Park", origin: .voiceNaming, at: t0)
        lee.doNotProfile = true
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll([avery, sam, ana, lee])
        let store = PersonaStore(paths: paths)
        func file(_ person: Person, check: Int?, statement: String = "") throws {
            var p = Persona(person: person.id.rawValue, updated: t0)
            p.evidence = [1, 4, 7].map { PersonaTraitsTests.moment($0) }
            var text = PersonaText(statement: statement, soDoThis: statement.isEmpty ? "" : "Open with the answer.", rating: .medium, written: t0, calls: 3, counter: 0)
            text.refused = statement.isEmpty ? ["topic: plan"] : nil
            text.check = check
            p.texts["\(person.id.rawValue)|order|answer_first|any"] = text
            try store.save(p)
        }
        func estimate() -> (calls: Int, requests: Int, input: Int, output: Int, dollars: Double) {
            PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { Double($0 + $1) })
        }
        XCTAssertEqual(estimate().requests, 0)
        // Sam: refused by the older check. Ana: a sentence that passed. Lee keeps no read. The owner gets no sentence.
        try file(sam, check: nil)
        try file(ana, check: nil, statement: "Ana asks for the answer first.")
        try file(lee, check: nil)
        try file(avery, check: nil)
        var e = estimate()
        XCTAssertEqual(e.calls, 0)
        XCTAssertEqual(e.requests, 1, "one person with a sentence that is due again")
        XCTAssertEqual(e.input, PersonaRunner.writeInputTokens, "at the sentence request's usual size")
        XCTAssertEqual(e.output, PersonaRunner.writeOutputTokens)
        XCTAssertEqual(e.dollars, Double(PersonaRunner.writeInputTokens + PersonaRunner.writeOutputTokens))
        try file(ana, check: 1)
        XCTAssertEqual(estimate().requests, 2)

        // A person whose due calls give a sentence request anyway is one request, not two.
        try call("c1", day: 1)
        try call("c2", day: 2)
        e = estimate()
        XCTAssertEqual(e.calls, 2)
        XCTAssertEqual(e.requests, 4, "two calls, Sam's sentences once, and Ana's")
        // The check of now refused it: at the person's next call, as before.
        try file(ana, check: PersonaWords.checkVersion)
        try file(sam, check: PersonaWords.checkVersion)
        XCTAssertEqual(estimate().requests, 3, "two calls and the sentences of the person in them")
    }
}
