import XCTest
@testable import MossadCore

/// How the persona step's sentences read: the person named once, then "he", "she", or "they", in plain English.
final class PersonaPlainWordsTests: XCTestCase {
    private let t0 = PersonaTraitsTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persona-plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private static let habits: [(String, String)] = [("order", "answer_first"), ("evidence", "comparison"), ("risk", "downside_first")]

    /// Three habits of 6 calls with a sentence that passes, and one of 2 calls with none yet.
    private func persona(_ id: String = "p") -> Persona {
        var p = Persona(person: id, updated: t0)
        for (dimension, value) in Self.habits {
            p.evidence += (0..<6).map { PersonaTraitsTests.moment($0 * 3 + 1, dimension, value) }
            p.texts["\(id)|\(dimension)|\(value)|any"] = PersonaText(statement: "When a figure comes up, Sam asks what it compares with.", soDoThis: "Bring a comparison.",
                                                                    rating: .medium, written: t0, calls: 6, counter: 0)
        }
        p.evidence += [2, 5].map { PersonaTraitsTests.moment($0, "decision", "in_the_room") }
        return p
    }

    private let nameLine = "P1's first name: Sam"

    func testEachRequestGivesTheFirstNameOnOneLineAndNothingElseOfTheName() {
        let traits = PersonaTraits.build(persona(), answers: [])
        let sentences = PersonaWriter.user(traits, first: "Sam", line: { _ in ("Compared with what, Sam?", nil) }, notTrue: ["P1 asks for numbers."])
        XCTAssertTrue(sentences.hasPrefix(nameLine + "\n\n"), sentences)
        XCTAssertEqual(sentences.components(separatedBy: "first name").count, 2, "one line")
        XCTAssertFalse(PersonaWriter.user(traits, line: { _ in nil }, notTrue: []).contains("first name"), "no name, no line")

        let shown = PersonaArchetype.strongest(traits)
        let archetype = PersonaArchetypeWriter.user(shown, current: nil, name: "Sam Carter", read: ["Sam Carter weighs the downside first."])
        XCTAssertTrue(archetype.hasPrefix(nameLine + "\n\n"), archetype)
        XCTAssertFalse(archetype.contains("Carter"), "the first name only")
        XCTAssertEqual(archetype.components(separatedBy: "Sam").count, 2, "everywhere else the person is P1")
        XCTAssertTrue(archetype.contains("- P1 weighs the downside first."))
        let again = PersonaArchetypeWriter.user(shown, current: nil, name: "Sam Carter", reasons: ["long"])
        XCTAssertTrue(again.hasPrefix(nameLine + "\n\n"), "in the second try too")
        XCTAssertTrue(PersonaArchetypeWriter.user(shown, current: nil, name: "Sam").hasPrefix(nameLine), "a name of one word is the first name")
    }

    func testThePromptsAskForTheNameOnceThenHeSheOrTheyInPlainEnglish() {
        for system in [PersonaWriter.system, PersonaArchetypeWriter.system] {
            for rule in ["Name P1 once", "write \"he\" or \"she\" when", "makes it clear", "\"they\" when it is not clear", "always write P1, never the first name",
                         "plain English", "out loud to a colleague", "one idea in each", "common words", "No coined noun", "no word in a special sense",
                         "If a word needs explaining, use the explanation instead of the word."] {
                XCTAssertTrue(system.contains(rule), rule)
            }
        }
        XCTAssertTrue(PersonaWriter.system.contains("one sentence of 22 words at most"), "the limits stay")
        XCTAssertTrue(PersonaArchetypeWriter.system.contains("what is known of how P1 thinks"), "the read's text counts too")
    }

    func testTheWordChecksLetTheWordsForAPersonPass() {
        let names: Set<String> = ["Ana Ruiz", "Lee Park", "He Lin", "Avery Webb"]
        let statements = ["When a figure comes up, Sam asks what it compares with before he agrees.",
                          "Sam asks for the answer first, and then she names who owns it.",
                          "Sam asks what can go wrong before they agree to a plan.",
                          "When a plan is new, Sam asks his own questions before any of theirs."]
        let acts = ["Bring him a comparison. He asks for one each time.", "Give her the answer first. She asks for the reasons after.", "Tell them the downside first. They decide after it.",
                    "Send their figures and his own before the call."]
        for (statement, act) in zip(statements, acts) {
            XCTAssertEqual(PersonaWords.problems(statement: statement, soDoThis: act, names: names, person: "Sam"), [], statement)
        }
        XCTAssertEqual(PersonaWords.problems(statement: "Sam asks Lin what a figure compares with.", soDoThis: "Bring a comparison.", names: names, person: "Sam"),
                       ["name: lin"], "another person's name is still refused")

        func archetype(line: String, superpower: String, kryptonite: String) -> [String] {
            PersonaWords.archetypeProblems(name: "The Auditor", line: line, superpower: superpower, kryptonite: kryptonite, traits: ["T1", "T2"], superpowerTrait: "T1",
                                           kryptoniteTrait: "T2", sent: ["T1", "T2"], names: names, person: "Sam Carter")
        }
        XCTAssertEqual(archetype(line: "Sam asks what a figure compares with before he says yes.", superpower: "Sam finds the gap in a figure. He names it early.",
                                 kryptonite: "A figure with no comparison loses him, so bring one."), [])
        XCTAssertEqual(archetype(line: "Sam asks what a figure compares with before she says yes.", superpower: "Sam finds the gap in a figure. She names it early.",
                                 kryptonite: "A figure with no comparison loses her, so bring one."), [])
        XCTAssertEqual(archetype(line: "Sam asks what a figure compares with before they say yes.", superpower: "Sam finds the gap in a figure. They name it early.",
                                 kryptonite: "A figure with no comparison loses them, so bring their team one."), [])
        XCTAssertEqual(archetype(line: "Sam asks Lin what a figure compares with.", superpower: "Sam finds the gap in a figure.", kryptonite: "Bring a comparison."),
                       ["name: lin"])
    }

    func testTheRunnerGivesTheFirstNameToBothRequests() async throws {
        let sam = Person(displayName: "Sam Carter", origin: .voiceNaming, at: t0)
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll([Person(displayName: "Avery Webb", isOwner: true, origin: .voiceNaming, at: t0), sam])
        try PersonaStore(paths: paths).save(persona(sam.id.rawValue))
        let model = ArchetypeStubModel(archetypes: [["name": "The Auditor", "line": "P1 asks what a figure compares with before he says yes.",
                                                     "superpower": "P1 finds the gap in a figure. He names it early.",
                                                     "kryptonite": "A figure with no comparison loses him, so bring one.", "traits": ["T1", "T2"],
                                                     "superpower_trait": "T1", "kryptonite_trait": "T2", "symbol": "scalemass"]])
        let now = t0.addingTimeInterval(40 * 86_400)
        let report = await PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { now }).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(model.kinds, ["traits", "archetype"])
        XCTAssertEqual(report.archetypes, 1)
        for user in model.users {
            XCTAssertTrue(user.hasPrefix(nameLine + "\n\n"), user)
            XCTAssertFalse(user.contains("Carter"))
        }
        let saved = try XCTUnwrap(try PersonaStore(paths: paths).load(sam.id.rawValue)?.archetype)
        XCTAssertEqual(saved.line, "Sam asks what a figure compares with before he says yes.", "the name once, by code")
        XCTAssertEqual(saved.superpower, "Sam finds the gap in a figure. He names it early.")
    }
}
