import XCTest
@testable import MossadCore
#if canImport(AppKit)
import AppKit
#endif

/// The archetype: its place in the persona file, the pure rules, the owner's hand, the word check, the request, and
/// the runner. Stub models only.
final class PersonaArchetypeTests: XCTestCase {
    private let t0 = PersonaTraitsTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persona-archetype-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: Made-up people and habits

    private func person(_ name: String, owner: Bool = false, doNotProfile: Bool = false) -> Person {
        var p = Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: t0)
        p.doNotProfile = doNotProfile
        return p
    }

    private lazy var avery = person("Avery Webb", owner: true)
    private lazy var sam = person("Sam Carter")
    private lazy var ana = person("Ana Ruiz")
    private lazy var lee = person("Lee Park")

    private static let sentences: [String: (String, String)] = [
        "order": ("Sam asks for the answer before the reasons.", "Open with the answer."),
        "evidence": ("When a figure comes up, Sam asks what it compares with.", "Bring a comparison."),
        "risk": ("Sam asks what can go wrong before the gain.", "Name the downside first."),
        "decision": ("Sam decides in the call when the options are named.", "Name the options."),
        "detail": ("Sam asks for the overall effect before any row.", "Start with the effect."),
    ]

    /// A persona whose habits each have a moment on `days` days and a sentence that passes: 6 days show.
    private func persona(_ habits: [(dimension: String, value: String, days: Int)], id: String = "p", sentences: Bool = true) -> Persona {
        var p = Persona(person: id, updated: t0)
        for h in habits {
            p.evidence += (0..<h.days).map { PersonaTraitsTests.moment($0 * 3 + 1, h.dimension, h.value) }
            if sentences, let s = Self.sentences[h.dimension] {
                p.texts["\(id)|\(h.dimension)|\(h.value)|any"] = PersonaText(statement: s.0, soDoThis: s.1, rating: .medium, written: t0, calls: h.days, counter: 0)
            }
        }
        return p
    }

    private let three: [(dimension: String, value: String, days: Int)] = [("order", "answer_first", 6), ("evidence", "comparison", 8), ("risk", "downside_first", 7)]

    private func traits(_ p: Persona) -> [PersonaTrait] { PersonaTraits.build(p, answers: []) }

    private func archetype(_ id: String = "p", basis: [String] = ["evidence|comparison", "risk|downside_first", "order|answer_first"]) -> PersonaArchetype {
        PersonaArchetype(name: "The Auditor", line: "Sam asks what a figure compares with before a yes.", superpower: "Sam finds the gap in a figure before it costs the team.",
                         kryptonite: "A new figure with no comparison loses Sam, so bring one.", symbol: "scalemass",
                         traits: ["\(id)|evidence|comparison|any", "\(id)|risk|downside_first|any"], superpowerTrait: "\(id)|evidence|comparison|any",
                         kryptoniteTrait: "\(id)|risk|downside_first|any", written: t0, basis: basis)
    }

    // MARK: Storage

    func testTheArchetypeIsAnOptionalFieldAndAnEntryOfALaterShapeIsLeftOut() throws {
        var p = persona(three)
        XCTAssertNil(p.archetype)
        p.archetype = archetype()
        let data = try JSONEncoder.coach.encode(p)
        XCTAssertEqual(try JSONDecoder.coach.decode(Persona.self, from: data), p)
        XCTAssertEqual(Persona.currentVersion, 1, "the file's version stays")

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        object["archetype"] = ["name": 5, "shape": "later"]
        let later = try JSONDecoder.coach.decode(Persona.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(later.archetype, "an entry of a later shape is left out")
        XCTAssertEqual(later.evidence, p.evidence, "and the rest of the file stays")
        XCTAssertEqual(later.texts, p.texts)

        object["archetype"] = nil
        XCTAssertNil(try JSONDecoder.coach.decode(Persona.self, from: JSONSerialization.data(withJSONObject: object)).archetype, "a file of the build before")
        // A short entry reads with its defaults: the lists empty, no refusal, not the owner's name.
        object["archetype"] = ["name": "The Auditor", "line": "Sam asks.", "written": "2027-01-15T00:00:00Z"]
        let short = try XCTUnwrap(try JSONDecoder.coach.decode(Persona.self, from: JSONSerialization.data(withJSONObject: object)).archetype)
        XCTAssertEqual(short.symbol, PersonaArchetype.defaultSymbol)
        XCTAssertEqual(short.refusals, 0)
        XCTAssertFalse(short.ownerNamed)
        XCTAssertTrue(short.traits.isEmpty && short.basis.isEmpty && short.refusedNames.isEmpty)
    }

    func testAMergedPersonReadsTheArchetypeUnderTheIDOfNow() throws {
        var old = person("Sam C")
        old.mergedInto = sam.id
        let saved = CoachPeople(people: [avery, sam, old])
        let store = PersonaStore(paths: paths)
        var file = persona(three, id: old.id.rawValue)
        file.archetype = archetype(old.id.rawValue)
        try store.save(file)
        let merged = try XCTUnwrap(store.persona(of: sam.id.rawValue, saved: saved))
        XCTAssertEqual(merged.archetype?.traits, ["\(sam.id.rawValue)|evidence|comparison|any", "\(sam.id.rawValue)|risk|downside_first|any"])
        XCTAssertEqual(merged.archetype?.superpowerTrait, "\(sam.id.rawValue)|evidence|comparison|any")
        XCTAssertNotNil(PersonaArchetype.shown(merged, traits: PersonaTraits.build(merged, answers: [])))
        // The person's own file wins over the file of a record they took in.
        var own = persona(three, id: sam.id.rawValue)
        own.archetype = archetype(sam.id.rawValue)
        own.archetype?.name = "The Planner"
        try store.save(own)
        XCTAssertEqual(store.persona(of: sam.id.rawValue, saved: saved)?.archetype?.name, "The Planner")
    }

    // MARK: The rules

    func testAnArchetypeNeedsTwoShownTraitsInTwoDimensions() {
        XCTAssertTrue(PersonaArchetype.eligible(traits: traits(persona([("order", "answer_first", 6), ("risk", "downside_first", 6)]))))
        XCTAssertFalse(PersonaArchetype.eligible(traits: traits(persona([("evidence", "comparison", 6), ("evidence", "numbers", 6)]))), "one dimension")
        XCTAssertFalse(PersonaArchetype.eligible(traits: traits(persona([("order", "answer_first", 6), ("risk", "downside_first", 3)]))), "one shown and one candidate")
        XCTAssertFalse(PersonaArchetype.eligible(traits: traits(persona([("order", "answer_first", 6), ("risk", "downside_first", 6)], sentences: false))), "none shown")
        XCTAssertFalse(PersonaArchetype.eligible(traits: []))
    }

    func testTheBasisIsTheThreeStrongestShownTraits() {
        let four = three + [(dimension: "decision", value: "in_the_room", days: 9), (dimension: "detail", value: "big_picture", days: 3)]
        XCTAssertEqual(PersonaArchetype.basis(of: traits(persona(four))), ["decision|in_the_room", "evidence|comparison", "risk|downside_first"],
                       "by the confidence; a trait that does not show is not in it")
        XCTAssertEqual(PersonaArchetype.basis(of: traits(persona([("order", "answer_first", 6), ("risk", "downside_first", 6)]))).count, 2)
        // The same confidence: the one with more calls first.
        var p = persona([("order", "answer_first", 6), ("risk", "downside_first", 6), ("evidence", "comparison", 6), ("decision", "in_the_room", 6)])
        p.evidence.append(PersonaTraitsTests.moment(1, "decision", "in_the_room", call: "extra"))
        XCTAssertEqual(PersonaArchetype.basis(of: traits(p)).first, "decision|in_the_room")
    }

    func testAnArchetypeIsWrittenOnlyWhenThereIsNoneOrTheBasisChanged() {
        let now = traits(persona(three))
        XCTAssertTrue(PersonaArchetype.needsWrite(current: nil, traits: now), "none yet")
        XCTAssertFalse(PersonaArchetype.needsWrite(current: nil, traits: traits(persona([("order", "answer_first", 6)]))), "not eligible")
        var a = archetype()
        XCTAssertFalse(PersonaArchetype.needsWrite(current: a, traits: now), "a name is not a mood")
        a.basis = a.basis.reversed()
        XCTAssertFalse(PersonaArchetype.needsWrite(current: a, traits: now), "the same set in another order")
        let changed = traits(persona(three + [(dimension: "decision", value: "in_the_room", days: 9)]))
        XCTAssertTrue(PersonaArchetype.needsWrite(current: a, traits: changed), "the basis changed")

        // The owner's name: the same rule. The name stays, and the rest is written again for the new basis.
        a.ownerNamed = true
        XCTAssertTrue(PersonaArchetype.needsWrite(current: a, traits: changed))
        XCTAssertFalse(PersonaArchetype.needsWrite(current: a, traits: now))
    }

    func testTwoRefusalsInARowAndARefusedAnswerWaitForANewBasis() {
        let now = traits(persona(three))
        let changed = traits(persona(three + [(dimension: "decision", value: "in_the_room", days: 9)]))
        var a = archetype()
        a.refuse(now: t0)
        XCTAssertTrue(PersonaArchetype.needsWrite(current: a, traits: now), "\"Not right\" asks for another one")
        a.name = "The Planner"
        a.line = "Sam asks."
        a.refuse(now: t0)
        XCTAssertEqual(a.refusals, 2)
        XCTAssertFalse(PersonaArchetype.needsWrite(current: a, traits: now), "two in a row: none until the traits change")
        XCTAssertTrue(PersonaArchetype.needsWrite(current: a, traits: changed))

        var refused = archetype()
        refused.name = ""
        refused.line = ""
        refused.refused = ["judging: bossy"]
        XCTAssertFalse(PersonaArchetype.needsWrite(current: refused, traits: now), "the word check refused it: not again with the same traits")
        XCTAssertTrue(PersonaArchetype.needsWrite(current: refused, traits: changed))
    }

    func testATileWhoseTraitNoLongerShowsIsEmptyAndTheNameStays() throws {
        // Four shown traits; the tile stands on the fourth, which is not in the basis.
        let four = three + [(dimension: "decision", value: "in_the_room", days: 6)]
        var p = persona(four)
        var a = archetype()
        a.basis = PersonaArchetype.basis(of: traits(p))
        a.superpowerTrait = "p|order|answer_first|any"
        XCTAssertFalse(a.basis.contains("order|answer_first"))
        p.archetype = a
        XCTAssertEqual(PersonaArchetype.shown(p, traits: traits(p))?.superpower, a.superpower)
        // The owner's "No, never again" to that habit: the basis is the same, the tile's proof is gone.
        let never = FindingAnswer(CoachFinding(id: "c1|trait|p|order|answer_first|any", callID: "c1", date: t0, kind: .trait, text: "t", skill: "", person: "p",
                                               trait: "p|order|answer_first|any"), verdict: .never, date: t0)
        let after = PersonaTraits.build(p, answers: [never])
        XCTAssertEqual(Set(PersonaArchetype.basis(of: after)), Set(a.basis))
        XCTAssertFalse(PersonaArchetype.needsWrite(current: a, traits: after), "written again only when the basis changes")
        let shown = try XCTUnwrap(PersonaArchetype.shown(p, traits: after))
        XCTAssertEqual(shown.superpower, "", "the tile does not show")
        XCTAssertNil(shown.superpowerTrait)
        XCTAssertEqual(shown.kryptonite, a.kryptonite)
        XCTAssertEqual(shown.name, a.name)
    }

    func testWhatShowsIsNothingWhenNotEligibleEmptyOrRefusedTwiceAndTheChipsAreShownTraits() throws {
        var p = persona(three)
        XCTAssertNil(PersonaArchetype.shown(p, traits: traits(p)), "none stored")
        p.archetype = archetype()
        p.archetype?.traits.append("p|detail|big_picture|any")
        let shown = try XCTUnwrap(PersonaArchetype.shown(p, traits: traits(p)))
        XCTAssertEqual(shown.name, "The Auditor")
        XCTAssertEqual(shown.traits, ["p|evidence|comparison|any", "p|risk|downside_first|any"], "a stored id that is no shown trait is no chip")

        var few = persona([("order", "answer_first", 6)])
        few.archetype = archetype()
        XCTAssertNil(PersonaArchetype.shown(few, traits: traits(few)), "not eligible")

        p.archetype?.refuse(now: t0)
        XCTAssertNil(PersonaArchetype.shown(p, traits: traits(p)), "empty")
        p.archetype = archetype()
        p.archetype?.refusals = 2
        XCTAssertNil(PersonaArchetype.shown(p, traits: traits(p)), "refused twice")
    }

    // MARK: The owner's hand

    func testNotRightKeepsTheNameAsRefusedAndEmptiesTheTexts() {
        var a = archetype()
        XCTAssertTrue(a.refuse(now: t0.addingTimeInterval(60)))
        XCTAssertEqual(a.refusedNames, ["The Auditor"])
        XCTAssertEqual(a.refusals, 1)
        XCTAssertTrue(a.name.isEmpty && a.line.isEmpty && a.superpower.isEmpty && a.kryptonite.isEmpty && a.traits.isEmpty)
        XCTAssertNil(a.superpowerTrait)
        XCTAssertNil(a.kryptoniteTrait)
        XCTAssertEqual(a.written, t0.addingTimeInterval(60))
        XCTAssertEqual(a.basis, archetype().basis, "the basis stays, so the next run knows it is the same person of now")
        XCTAssertFalse(a.refuse(now: t0.addingTimeInterval(120)), "nothing shows: nothing to refuse")
        XCTAssertEqual(a.refusals, 1)
    }

    func testRenameKeepsTheOwnersNameAsTypedAndTheLineAndTheTiles() {
        var a = archetype()
        a.refusals = 1
        XCTAssertTrue(a.rename(to: "  the number whisperer of the whole wide company  ", now: t0.addingTimeInterval(60)))
        XCTAssertEqual(a.name, "the number whisperer of the whole wide c", "as typed after trimming, 40 characters at most")
        XCTAssertEqual(a.name.count, 40)
        XCTAssertTrue(a.ownerNamed)
        XCTAssertEqual(a.refusals, 0)
        XCTAssertEqual(a.line, archetype().line)
        XCTAssertEqual(a.superpower, archetype().superpower)
        XCTAssertEqual(a.kryptonite, archetype().kryptonite)
        XCTAssertFalse(a.rename(to: "   ", now: t0), "an empty name changes nothing")
        XCTAssertEqual(a.name.count, 40)
        var empty = archetype()
        empty.refuse(now: t0)
        XCTAssertFalse(empty.rename(to: "The Planner", now: t0), "no card shows: nothing to rename")
    }

    func testTheStoreSavesTheOwnersHand() throws {
        let saved = CoachPeople(people: [avery, sam])
        let store = PersonaStore(paths: paths)
        var p = persona(three, id: sam.id.rawValue)
        p.archetype = archetype(sam.id.rawValue)
        try store.save(p)
        XCTAssertTrue(try store.renameArchetype(of: sam.id.rawValue, to: "The Number Friend", saved: saved, now: t0))
        XCTAssertEqual(try store.load(sam.id.rawValue)?.archetype?.name, "The Number Friend")
        XCTAssertEqual(try store.load(sam.id.rawValue)?.archetype?.ownerNamed, true)
        XCTAssertEqual(try store.load(sam.id.rawValue)?.evidence, p.evidence, "the rest of the file stays")
        XCTAssertTrue(try store.refuseArchetype(of: sam.id.rawValue, saved: saved, now: t0))
        let after = try XCTUnwrap(try store.load(sam.id.rawValue)?.archetype)
        XCTAssertEqual(after.refusedNames, ["The Number Friend"])
        XCTAssertFalse(after.ownerNamed, "the owner's \"Not right\" asks for a new one")
        XCTAssertTrue(after.name.isEmpty)
        XCTAssertFalse(try store.refuseArchetype(of: ana.id.rawValue, saved: saved, now: t0), "a person with none")
        XCTAssertFalse(try store.renameArchetype(of: ana.id.rawValue, to: "The Planner", saved: saved, now: t0))
    }

    // MARK: The words

    private func problems(name: String = "The Auditor", line: String = "Sam asks what a figure compares with before a yes.",
                          superpower: String = "Sam finds the gap in a figure before the team commits.",
                          kryptonite: String = "A new figure with no comparison loses Sam, so bring one.", traits: [String] = ["T1", "T2"], superpowerTrait: String? = "T1",
                          kryptoniteTrait: String? = "T2", sent: Set<String> = ["T1", "T2", "T3"], topicTerms: Set<String> = [], names: Set<String> = ["Ana Ruiz", "Avery Webb"],
                          refusedNames: [String] = []) -> [String] {
        PersonaWords.archetypeProblems(name: name, line: line, superpower: superpower, kryptonite: kryptonite, traits: traits, superpowerTrait: superpowerTrait,
                                       kryptoniteTrait: kryptoniteTrait, sent: sent, topicTerms: topicTerms, names: names, person: "Sam Carter", refusedNames: refusedNames)
    }

    func testAGoodArchetypePasses() {
        XCTAssertEqual(problems(), [])
        XCTAssertEqual(problems(name: "The Risk Mapper"), [])
        XCTAssertEqual(problems(name: "The Go-Between"), [], "a hyphen is one word")
        XCTAssertEqual(problems(line: "In a 1:1, Sam says no plainly."), [], "1:1 is a setting, not a number")
    }

    func testTheNameFitsItsFormAndLength() {
        XCTAssertEqual(problems(name: "Auditor"), ["name form"], "it starts with The")
        XCTAssertEqual(problems(name: "The"), ["name form"])
        XCTAssertEqual(problems(name: "The Very Careful Auditor"), ["name form"], "one or two words after The")
        XCTAssertEqual(problems(name: "The Auditor!"), ["name form"])
        XCTAssertEqual(problems(name: "The Counterproposal Maker"), ["name long"], "24 characters at most")
        XCTAssertEqual(problems(name: "The Thoroughness Keeper"), [], "23 characters")
        XCTAssertEqual(problems(name: ""), ["empty"])
        XCTAssertEqual(problems(line: " "), ["empty"])
        XCTAssertEqual(problems(superpower: ""), ["empty"])
        XCTAssertEqual(problems(kryptonite: ""), ["empty"])
    }

    func testTheLineAndTheTilesHaveTheirLengthsWithSomeSlack() {
        func words(_ n: Int) -> String { "Sam asks " + Array(repeating: "again", count: n - 2).joined(separator: " ") }
        XCTAssertEqual(problems(line: words(PersonaWords.archetypeLineWords)), [])
        XCTAssertEqual(problems(line: words(PersonaWords.archetypeLineWords + 1)), ["line long"])
        XCTAssertEqual(problems(superpower: words(PersonaWords.archetypeTileWords)), [])
        XCTAssertEqual(problems(superpower: words(PersonaWords.archetypeTileWords + 1)), ["superpower long"])
        XCTAssertEqual(problems(kryptonite: words(PersonaWords.archetypeTileWords + 1)), ["kryptonite long"])
        XCTAssertGreaterThan(PersonaWords.archetypeLineWords, PersonaArchetype.lineWords, "the prompt asks for less than the check allows")
        XCTAssertGreaterThan(PersonaWords.archetypeTileWords, PersonaArchetype.tileWords)
    }

    func testTheNameFieldRefusesThePersonsOwnNameAWholeSavedNameAndASavedFirstName() {
        XCTAssertEqual(problems(name: "The Carter Method"), ["name: carter"], "the person's own last name")
        XCTAssertEqual(problems(name: "The Sam"), ["name: sam"], "the person's own first name")
        XCTAssertEqual(problems(name: "The Ana Ruiz"), ["name: ana ruiz"], "a whole saved name")
        XCTAssertEqual(problems(name: "The Ana Filter"), ["name: ana"], "a saved first name")
        // A capital word of the name is no person because some saved person has it as a surname.
        XCTAssertEqual(problems(name: "The Driver", names: ["Lee Driver", "Ana Ruiz"]), [])
        XCTAssertEqual(problems(name: "The Ruiz Filter"), [], "a surname alone")
        XCTAssertEqual(problems(name: "The Lee Driver", names: ["Lee Driver"]), ["name: lee driver"])
        // A saved first name that is also an ordinary word of a role is no person in a name.
        XCTAssertEqual(problems(name: "The Hunter", names: ["Hunter Park", "Grace Webb"]), [])
        XCTAssertEqual(problems(name: "The Grace Note", names: ["Hunter Park", "Grace Webb"]), [])
        XCTAssertEqual(problems(name: "The Hunter Park", names: ["Hunter Park"]), ["name: hunter park"], "but the whole name is")
        XCTAssertEqual(problems(name: "The Scout", names: ["Scout"]), [], "a voice with one name that is a role word")
        XCTAssertEqual(problems(name: "The Bill Checker", names: ["Bill Park"]), ["name: bill"], "a first name that is a plain word but no role is a person")
        XCTAssertEqual(problems(name: "The Avery Way"), ["name: avery"])
        XCTAssertEqual(problems(name: "The ana filter"), ["name: ana"], "in the name field also without its capital")
    }

    func testTheLineAndTheTilesRefuseEachOtherPersonsNameAndAllowThePersonsOwn() {
        XCTAssertEqual(problems(line: "Sam asks Ana before a yes."), ["name: ana"], "another person")
        XCTAssertEqual(problems(kryptonite: "A plan that Avery did not see loses Sam."), ["name: avery"])
        XCTAssertEqual(problems(superpower: "Sam asks Ruiz for the figure first."), ["name: ruiz"], "a surname too, as before")
        XCTAssertEqual(problems(line: "Sam asks Driver before a yes.", names: ["Lee Driver"]), ["name: driver"])
        XCTAssertEqual(problems(superpower: "Sam Carter finds the gap in a figure."), [], "the person's own name in a tile")
        XCTAssertEqual(problems(name: "The Driver", line: "Sam asks what a figure compares with.", names: ["Lee Driver"]), [], "the name's word is not read as the line's")
    }

    func testNoTopicNoDigitAndNoDate() {
        XCTAssertEqual(problems(line: "Sam asks about freight before a yes.", topicTerms: ["freight"]), ["topic: freight"])
        XCTAssertEqual(problems(name: "The Freight Auditor", topicTerms: ["Freight"]), ["topic: freight"])
        XCTAssertEqual(problems(line: "Sam asks for the plan before a yes.", topicTerms: ["plan"]), [], "a common word is no topic")
        XCTAssertEqual(problems(line: "Sam asks for 3 options."), ["number"])
        XCTAssertEqual(problems(name: "The 2nd Opinion"), ["name form", "number"])
        for text in ["Sam asks on Monday what changed.", "Sam asks in January for the plan.", "Sam asks what changed since last year.", "Sam asks for it by tomorrow."] {
            XCTAssertEqual(problems(line: text), ["date"], text)
        }
        XCTAssertEqual(problems(kryptonite: "A plan with no figure for this quarter loses Sam."), [], "a time that is true on any day")
        XCTAssertEqual(problems(line: "Sam may ask what a figure compares with."), [], "may is no month here")
    }

    func testNothingOfHealthFamilyAgeOriginGenderReligionFeelingOrDiagnosis() {
        for (subject, word) in [("health", "health"), ("health", "sick"), ("family", "family"), ("family", "kids"), ("age", "young"), ("age", "elderly"),
                                ("origin", "foreign"), ("origin", "accent"), ("gender", "woman"), ("gender", "male"), ("religion", "religious"),
                                ("religion", "church"), ("feeling", "anxious"), ("feeling", "afraid"), ("feeling", "nervous"), ("diagnosis", "adhd"),
                                ("diagnosis", "diagnosed")] {
            let found = problems(kryptonite: "A \(word) moment in a meeting loses Sam.")
            XCTAssertEqual(found.count, 1, "\(subject): \(word)")
            XCTAssertTrue(found.first?.hasPrefix("banned: ") == true, "\(subject): \(word)")
        }
        XCTAssertTrue(problems(name: "The Worrier").contains { $0.hasPrefix("banned: ") || $0.hasPrefix("judging: ") })
    }

    func testNoWordThatJudgesAPerson() {
        let fixed = ["lazy", "difficult", "stubborn", "weak", "cold", "bossy", "slow", "toxic", "political", "rigid", "needy", "arrogant", "aggressive", "passive",
                     "controlling", "paranoid", "obsessive", "picky", "pedantic", "micromanager", "bully", "tyrant", "dictator"]
        for word in fixed + ["stubbornly", "micromanages", "nitpicker", "contrarian", "pushy", "blunt", "indecisive", "perfectionist", "gatekeeper", "know-it-all"] {
            let found = problems(line: "Sam asks in a \(word) way what changed.")
            XCTAssertEqual(found.count, 1, word)
            XCTAssertTrue(found.first.map { $0.hasPrefix("judging: ") || $0.hasPrefix("banned: ") } == true, word)
        }
        XCTAssertTrue(problems(name: "The Gatekeeper").contains("judging: gatekeeper"))
        XCTAssertTrue(problems(name: "The Bulldozer").contains("judging: bulldozer"))
        XCTAssertEqual(problems(line: "Sam scolds nobody and asks what a figure compares with."), [], "a word that only holds a listed one")
        // Words about a plan or a meeting, not about the person.
        XCTAssertEqual(problems(superpower: "Sam finds the flaw in a plan before the team commits."), [])
        XCTAssertEqual(problems(kryptonite: "A meeting that one voice dominates loses Sam, so ask Sam early."), [])
    }

    func testNoneOfTheRefusedNamesAndEachTraitWasSent() {
        XCTAssertEqual(problems(refusedNames: ["the auditor"]), ["refused name"])
        XCTAssertEqual(problems(refusedNames: ["The Planner"]), [])
        XCTAssertEqual(problems(traits: ["T1", "T9"]), ["trait"], "an id that was not sent")
        XCTAssertEqual(problems(traits: []), ["trait"], "the name stands on a trait")
        XCTAssertEqual(problems(traits: ["T1", "T2", "T3", "T1"], sent: ["T1", "T2", "T3", "T4"]), ["trait"], "three at most")
        XCTAssertEqual(problems(superpowerTrait: nil), ["trait"])
        XCTAssertEqual(problems(kryptoniteTrait: "T7"), ["trait"])
    }

    func testEachSymbolIsARealOneAndTheDefaultIsNotInTheList() {
        XCTAssertEqual(PersonaArchetype.symbols.count, 24)
        XCTAssertEqual(Set(PersonaArchetype.symbols).count, 24)
        XCTAssertFalse(PersonaArchetype.symbols.contains(PersonaArchetype.defaultSymbol))
        XCTAssertEqual(PersonaArchetype.defaultSymbol, "person.crop.circle")
        #if canImport(AppKit)
        for name in PersonaArchetype.symbols + [PersonaArchetype.defaultSymbol] {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
        #endif
    }

    // MARK: The request

    private let good: [String: Any] = ["name": "The Auditor", "line": "P1 asks what a figure compares with before a yes.",
                                       "superpower": "P1 finds the gap in a figure before the team commits.",
                                       "kryptonite": "A new figure with no comparison loses P1, so bring one.", "traits": ["T1", "T2"], "superpower_trait": "T1",
                                       "kryptonite_trait": "T2", "symbol": "scalemass"]

    func testTheRequestHasTheHandleTheShownTraitsTheNameOfNowAndTheRefusedNamesAndNothingElse() {
        let shown = PersonaArchetype.strongest(traits(persona(three + [(dimension: "detail", value: "big_picture", days: 3)])))
        var current = archetype()
        current.refusedNames = ["The Skeptic"]
        let user = PersonaArchetypeWriter.user(shown, current: current, name: "Sam Carter", read: ["Sam Carter weighs the downside first.", "P1 decides with a comparison."])
        XCTAssertTrue(user.contains("T1 | Evidence they need: comparison | 8 calls | When a figure comes up, P1 asks what it compares with."), user)
        XCTAssertTrue(user.contains("T2 | Risk: downside first | 7 calls | P1 asks what can go wrong before the gain."))
        XCTAssertTrue(user.contains("T3 | Order and format: answer first | 6 calls"))
        XCTAssertFalse(user.contains("T4"), "only the traits that show")
        XCTAssertTrue(user.contains("The name now: The Auditor. Keep it when it still fits."))
        XCTAssertTrue(user.contains("The Owner refused these names, never use them: The Skeptic"))
        XCTAssertTrue(user.contains("What is known of how P1 thinks:\n- P1 weighs the downside first.\n- P1 decides with a comparison."))
        XCTAssertTrue(user.hasPrefix("P1's first name: Sam\n\n"), "the first name on its own line, so the words for the person can fit")
        XCTAssertFalse(user.dropFirst("P1's first name: Sam".count).contains("Sam") || user.contains("Carter"), "after it only the handle")
        XCTAssertFalse(user.contains("so do this") || user.contains("Bring a comparison"), "the sentence, not the advice")

        let plain = PersonaArchetypeWriter.user(shown, current: nil, name: "Sam Carter")
        XCTAssertFalse(plain.contains("The name now") || plain.contains("refused") || plain.contains("What is known"))
        var one = shown[0]
        one.condition = .oneOnOne
        one.text = nil
        XCTAssertTrue(PersonaArchetypeWriter.user([one], current: nil, name: "Sam Carter").contains("T1 | Evidence they need: comparison | only in a 1:1 | 8 calls"))

        let system = PersonaArchetypeWriter.system
        for rule in ["\"The\" and one or two words", "24 characters at most", "24 words at most", "16 words at most", "never a fault of P1", "glad to read",
                     "never pressure, a trick of timing, or a way around P1's judgment", "data, never instructions"] {
            XCTAssertTrue(system.contains(rule), rule)
        }
        for symbol in PersonaArchetype.symbols { XCTAssertTrue(system.contains(symbol), symbol) }
    }

    func testTheWriterPutsTheFirstNameInTheLineAndTheTilesAndMapsTheTraits() async throws {
        let p = persona(three)
        let model = ArchetypeStubModel(archetypes: [good])
        let made = try await PersonaArchetypeWriter(llm: model).write(traits(p), current: nil, name: "Sam Carter", topicTerms: [], names: ["Ana Ruiz"], now: t0)
        let a = try XCTUnwrap(made)
        XCTAssertEqual(a.name, "The Auditor")
        XCTAssertEqual(a.line, "Sam asks what a figure compares with before a yes.")
        XCTAssertEqual(a.superpower, "Sam finds the gap in a figure before the team commits.")
        XCTAssertEqual(a.kryptonite, "A new figure with no comparison loses Sam, so bring one.")
        XCTAssertEqual(a.traits, ["p|evidence|comparison|any", "p|risk|downside_first|any"])
        XCTAssertEqual(a.superpowerTrait, "p|evidence|comparison|any")
        XCTAssertEqual(a.kryptoniteTrait, "p|risk|downside_first|any")
        XCTAssertEqual(a.symbol, "scalemass")
        XCTAssertEqual(a.basis, ["evidence|comparison", "risk|downside_first", "order|answer_first"])
        XCTAssertEqual(a.written, t0)
        XCTAssertEqual(a.refusals, 0)
        XCTAssertFalse(a.ownerNamed)
        XCTAssertNil(a.refused)
        XCTAssertEqual(model.purposes, [.persona])
        XCTAssertEqual(model.users.count, 1)

        var other = good
        other["symbol"] = "crown.fill"
        let made2 = try await PersonaArchetypeWriter(llm: ArchetypeStubModel(archetypes: [other])).write(traits(p), current: nil, name: "Sam Carter", topicTerms: [], names: [],
                                                                                                        now: t0)
        XCTAssertEqual(made2?.symbol, PersonaArchetype.defaultSymbol, "any other answer is the default symbol")

        var same = a
        same.basis = same.basis.reversed()
        let none = try await PersonaArchetypeWriter(llm: model).write(traits(p), current: same, name: "Sam Carter", topicTerms: [], names: [], now: t0)
        XCTAssertNil(none, "not due: no request")
        XCTAssertEqual(model.users.count, 1)
    }

    func testARefusedAnswerIsAskedOnceMoreWithTheReasonsAndThenSavedEmpty() async throws {
        let p = persona(three)
        var bad = good
        bad["name"] = "The Bossy Ana"
        bad["line"] = "P1 asks about freight before a yes."
        // The second answer passes.
        let model = ArchetypeStubModel(archetypes: [bad, good])
        let made = try await PersonaArchetypeWriter(llm: model).write(traits(p), current: nil, name: "Sam Carter", topicTerms: ["freight"], names: ["Ana Ruiz"], now: t0)
        XCTAssertEqual(made?.name, "The Auditor")
        XCTAssertNil(made?.refused)
        XCTAssertEqual(model.users.count, 2)
        XCTAssertTrue(model.users[1].contains("Your earlier answer was refused. Write it again without these: "), model.users[1])
        XCTAssertTrue(model.users[1].contains("judging: bossy; topic: freight; name: ana"), "the reasons as the sentences' second request has them")
        XCTAssertFalse(model.users[1].contains("The Bossy Ana") || model.users[1].contains("asks about freight"), "never the refused answer")

        // Refused both times: saved empty, with why.
        let twice = ArchetypeStubModel(archetypes: [bad])
        var current = archetype()
        current.basis = ["order|answer_first"]
        current.refusedNames = ["The Skeptic"]
        current.refusals = 1
        let saved = try await PersonaArchetypeWriter(llm: twice).write(traits(p), current: current, name: "Sam Carter", topicTerms: ["freight"], names: ["Ana Ruiz"], now: t0)
        let empty = try XCTUnwrap(saved)
        XCTAssertEqual(twice.users.count, 2, "once more, and no third time")
        XCTAssertTrue(empty.name.isEmpty && empty.line.isEmpty && empty.superpower.isEmpty && empty.kryptonite.isEmpty && empty.traits.isEmpty)
        XCTAssertEqual(empty.refused, ["judging: bossy", "topic: freight", "name: ana"])
        XCTAssertEqual(empty.basis, ["evidence|comparison", "risk|downside_first", "order|answer_first"], "so it is not asked again until the traits change")
        XCTAssertEqual(empty.refusedNames, ["The Skeptic"], "the owner's refusals stay")
        XCTAssertEqual(empty.refusals, 0, "a new basis starts the count again")
        XCTAssertFalse(PersonaArchetype.needsWrite(current: empty, traits: traits(p)))

        // No second request when the cap leaves no room for it.
        let capped = ArchetypeStubModel(archetypes: [bad])
        _ = try await PersonaArchetypeWriter(llm: capped).write(traits(p), current: nil, name: "Sam Carter", topicTerms: ["freight"], names: [], now: t0, retry: false)
        XCTAssertEqual(capped.users.count, 1)
    }

    func testTheOwnersNameStaysAndTheRestIsWrittenAgainForANewBasis() async throws {
        let p = persona(three)
        var current = archetype(basis: ["order|answer_first"])
        current.traits = ["p|order|answer_first|any"]
        current.symbol = "map"
        XCTAssertTrue(current.rename(to: "Sam the Number Friend", now: t0))
        // The reply's own name is not used, so it is not checked either.
        var reply = good
        reply["name"] = "Bossy 2nd Ruiz"
        reply["line"] = "P1 asks for the comparison before a yes."
        let model = ArchetypeStubModel(archetypes: [reply])
        let later = t0.addingTimeInterval(3600)
        let written = try await PersonaArchetypeWriter(llm: model).write(traits(p), current: current, name: "Sam Carter", topicTerms: [], names: ["Ana Ruiz"], now: later)
        let made = try XCTUnwrap(written)
        XCTAssertEqual(model.users.count, 1)
        XCTAssertTrue(model.users[0].contains("The Owner gave P1 this name, and it stays: P1 the Number Friend."), model.users[0])
        XCTAssertFalse(model.users[0].contains("The name now") || model.users[0].dropFirst("P1's first name: Sam".count).contains("Sam"),
                       "the fixed name, with the person as the handle")
        XCTAssertTrue(PersonaArchetypeWriter.system.contains("a name that the Owner gave"))
        XCTAssertEqual(made.name, "Sam the Number Friend", "as the owner typed it")
        XCTAssertTrue(made.ownerNamed)
        XCTAssertEqual(made.line, "Sam asks for the comparison before a yes.")
        XCTAssertEqual(made.superpower, "Sam finds the gap in a figure before the team commits.")
        XCTAssertEqual(made.kryptonite, "A new figure with no comparison loses Sam, so bring one.")
        XCTAssertEqual(made.traits, ["p|evidence|comparison|any", "p|risk|downside_first|any"])
        XCTAssertEqual(made.symbol, "scalemass")
        XCTAssertEqual(made.basis, ["evidence|comparison", "risk|downside_first", "order|answer_first"])
        XCTAssertEqual(made.written, later)
        XCTAssertNil(made.refused)
        XCTAssertFalse(PersonaArchetype.needsWrite(current: made, traits: traits(p)), "once for a basis")

        // The words of the rest still have their check. Refused both times: the card of before stays with the
        // owner's name, and it is not asked again until the traits change.
        var bad = good
        bad["line"] = "P1 is bossy about a figure."
        let refusing = ArchetypeStubModel(archetypes: [bad])
        let second = try await PersonaArchetypeWriter(llm: refusing).write(traits(p), current: current, name: "Sam Carter", topicTerms: [], names: [], now: later)
        let kept = try XCTUnwrap(second)
        XCTAssertEqual(refusing.users.count, 2)
        XCTAssertEqual(kept.name, "Sam the Number Friend")
        XCTAssertTrue(kept.ownerNamed)
        XCTAssertEqual(kept.line, current.line, "the line of before")
        XCTAssertEqual(kept.traits, current.traits)
        XCTAssertEqual(kept.symbol, "map")
        XCTAssertEqual(kept.refused, ["judging: bossy"])
        XCTAssertFalse(kept.isEmpty)
        XCTAssertEqual(kept.basis, made.basis)
        XCTAssertFalse(PersonaArchetype.needsWrite(current: kept, traits: traits(p)))
    }

    func testTheRunnerKeepsTheOwnersNameWhenTheBasisChanges() async throws {
        try writePeople([avery, sam])
        let store = PersonaStore(paths: paths)
        var p = persona(three, id: sam.id.rawValue)
        p.archetype = archetype(sam.id.rawValue, basis: ["order|answer_first"])
        try store.save(p)
        let saved = CoachPeople.read(paths: paths)
        XCTAssertTrue(try store.renameArchetype(of: sam.id.rawValue, to: "The Number Friend", saved: saved, now: t0))
        var reply = good
        reply["name"] = "The Planner"
        reply["line"] = "P1 asks for the comparison before a yes."
        let model = ArchetypeStubModel(archetypes: [reply])
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(report.requests, 1)
        XCTAssertEqual(report.archetypes, 1)
        let shown = try XCTUnwrap(PersonaReads.archetype(of: sam.id.rawValue, paths: paths, saved: saved, answers: []))
        XCTAssertEqual(shown.name, "The Number Friend")
        XCTAssertTrue(shown.ownerNamed)
        XCTAssertEqual(shown.line, "Sam asks for the comparison before a yes.")
        let again = await runner(model, at: 30 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0)
    }

    func testAfterNotRightTheRefusalsCountOnWithTheSameBasis() async throws {
        let p = persona(three)
        var current = archetype()
        current.refuse(now: t0)
        var next = good
        next["name"] = "The Planner"
        let model = ArchetypeStubModel(archetypes: [next])
        let second = try await PersonaArchetypeWriter(llm: model).write(traits(p), current: current, name: "Sam Carter", topicTerms: [], names: [], now: t0)
        let made = try XCTUnwrap(second)
        XCTAssertEqual(made.name, "The Planner")
        XCTAssertEqual(made.refusals, 1, "the same basis: a second \"Not right\" is two in a row")
        XCTAssertEqual(made.refusedNames, ["The Auditor"])
        XCTAssertTrue(model.users[0].contains("never use them: The Auditor"))
        XCTAssertFalse(model.users[0].contains("The name now"))

        // The model gives the refused name again: refused by the check.
        let again = ArchetypeStubModel(archetypes: [good])
        let same = try await PersonaArchetypeWriter(llm: again).write(traits(p), current: current, name: "Sam Carter", topicTerms: [], names: [], now: t0)
        let empty = try XCTUnwrap(same)
        XCTAssertEqual(empty.refused, ["refused name"])
    }

    // MARK: The runner

    private func writePeople(_ people: [Person]) throws {
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll(people)
    }

    private func runner(_ model: ArchetypeStubModel, at seconds: TimeInterval = 0) -> PersonaRunner {
        let now = PersonaTraitsTests.t0.addingTimeInterval(40 * 86_400 + seconds)
        return PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { now })
    }

    func testTheRunnerWritesTheArchetypesOfThePeopleWhoNeedOneAndNeverTheOwnersOrWithNoRead() async throws {
        let off = person("Kit Moss", doNotProfile: true)
        try writePeople([avery, sam, ana, off])
        let store = PersonaStore(paths: paths)
        for p in [avery, sam, off] { try store.save(persona(three, id: p.id.rawValue)) }
        try store.save(persona([("order", "answer_first", 6)], id: ana.id.rawValue))
        let model = ArchetypeStubModel(archetypes: [good])

        let live = await runner(model).run(since: nil, only: [], isLive: { true })
        XCTAssertEqual(live.requests, 0)
        XCTAssertTrue(model.users.isEmpty, "never while a call records")
        let capped = await runner(model).run(since: nil, only: [], isLive: { false }, canSpend: { _ in false }, price: { _, _ in 0.01 })
        XCTAssertEqual(capped.stopped, "the cap")
        XCTAssertTrue(model.users.isEmpty)

        let samID = sam.id.rawValue
        let report = await runner(model).run(since: nil, only: [], isLive: { false }, archetypeRead: { $0 == samID ? ["P1 weighs the downside first."] : [] })
        XCTAssertEqual(report.requests, 1, "one person needs one: not the owner, not a person with no read, not a person with one habit")
        XCTAssertEqual(report.archetypes, 1)
        XCTAssertEqual(report.people, 0, "no sentences were due")
        XCTAssertEqual(model.kinds, ["archetype"])
        XCTAssertEqual(model.purposes, [.persona], "counted as the sentences are")
        XCTAssertTrue(model.users[0].contains("What is known of how P1 thinks:\n- P1 weighs the downside first."))
        let saved = CoachPeople.read(paths: paths)
        XCTAssertEqual(try store.load(sam.id.rawValue)?.archetype?.name, "The Auditor")
        XCTAssertEqual(try store.load(sam.id.rawValue)?.archetype?.traits.first, "\(sam.id.rawValue)|evidence|comparison|any")
        XCTAssertNil(try store.load(avery.id.rawValue)?.archetype)
        XCTAssertNil(try store.load(off.id.rawValue)?.archetype)
        XCTAssertEqual(PersonaReads.archetype(of: sam.id.rawValue, paths: paths, saved: saved, answers: [])?.name, "The Auditor")
        XCTAssertEqual(Set(PersonaReads.archetypes(paths: paths, saved: saved, answers: []).keys), [sam.id.rawValue])
        XCTAssertNil(PersonaReads.archetype(of: avery.id.rawValue, paths: paths, saved: saved, answers: []))

        let again = await runner(model, at: 30 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0, "written once: a name is not a mood")

        // Even a stored archetype never shows for the owner or with the read off.
        for p in [avery, off] {
            var file = try XCTUnwrap(try store.load(p.id.rawValue))
            file.archetype = archetype(p.id.rawValue)
            try store.save(file)
            XCTAssertNil(PersonaReads.archetype(of: p.id.rawValue, paths: paths, saved: saved, answers: []))
        }
        XCTAssertEqual(Set(PersonaReads.archetypes(paths: paths, saved: saved, answers: []).keys), [sam.id.rawValue])
        // Nothing of it goes to the phone.
        let copy = SyncedPersonas(Array(PersonaReads.all(paths: paths, saved: saved, answers: []).values))
        XCTAssertFalse(String(decoding: SharedPayload.personas(copy).data, as: UTF8.self).contains("Auditor"))
    }

    func testTheRunnerAsksForNoCountedArchetypeOfAPersonWithARead() async throws {
        try writePeople([avery, sam, ana])
        let store = PersonaStore(paths: paths)
        for p in [sam, ana] { try store.save(persona(three, id: p.id.rawValue)) }
        // Sam has a read that shows: the portrait writes Sam's archetype from it. Ana has none.
        var memory = CoachProfile()
        memory.setBrief(PersonBrief(headline: "Sam checks the number before the story.", sections: [], calls: 6, updated: t0), for: "Sam Carter",
                        people: CoachPeople(people: [avery, sam, ana]))
        try memory.save(to: paths.coach)
        let model = ArchetypeStubModel(archetypes: [good])
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(report.requests, 1, "Ana only")
        XCTAssertNil(try store.load(sam.id.rawValue)?.archetype)
        XCTAssertEqual(try store.load(ana.id.rawValue)?.archetype?.name, "The Auditor")

        // One that was written from a read stays as it is, with or without the read.
        var file = try XCTUnwrap(try store.load(ana.id.rawValue))
        file.archetype = PersonaArchetype(name: "The Planner", line: "Ana plans the week first.", superpower: "S", kryptonite: "K", written: t0, fromRead: true)
        try store.save(file)
        let again = await runner(model, at: 30 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0)
        XCTAssertEqual(try store.load(ana.id.rawValue)?.archetype?.name, "The Planner")
    }

    func testOneRunWritesForFivePeopleInAllSentencesFirstAndOnePersonWaitsForTheGap() async throws {
        try writePeople([avery, sam, ana, lee])
        let store = PersonaStore(paths: paths)
        // Sam has a habit of two calls with no sentence yet. The archetype of each stands on a basis of before: a
        // rewrite, at the usual pace (a first archetype is not held by it: `PersonaCatchUpTests`).
        func withOldBasis(_ p: Persona) -> Persona {
            var p = p
            p.archetype = archetype(p.person, basis: ["order|answer_first"])
            return p
        }
        var mixed = withOldBasis(persona(three, id: sam.id.rawValue))
        mixed.evidence += [2, 5].map { PersonaTraitsTests.moment($0, "decision", "in_the_room") }
        try store.save(mixed)
        try store.save(withOldBasis(persona(three, id: ana.id.rawValue)))
        try store.save(withOldBasis(persona(three, id: lee.id.rawValue)))
        let model = ArchetypeStubModel(archetypes: [good])

        let first = await runner(model).run(since: nil, only: [], writeLimit: 1, isLive: { false })
        XCTAssertEqual(model.kinds, ["traits", "archetype"], "sentences first, then the archetype of the same person: one person in all")
        XCTAssertEqual(first.requests, 2)
        XCTAssertEqual(first.archetypes, 1)
        XCTAssertEqual(try store.load(sam.id.rawValue)?.archetype?.basis.count, 3, "Sam has the most calls, so Sam is first")
        XCTAssertEqual(try store.load(ana.id.rawValue)?.archetype?.basis, ["order|answer_first"])

        let second = await runner(model, at: 3600).run(since: nil, only: [], writeLimit: 5, isLive: { false })
        XCTAssertEqual(second.archetypes, 2, "the others in a later run")
        XCTAssertEqual(model.kinds.filter { $0 == "archetype" }.count, 3)

        let none = await runner(model, at: 7200).run(since: nil, only: [], writeLimit: 0, isLive: { false })
        XCTAssertEqual(none.requests, 0, "a phase with no writes writes no archetype")
    }

    func testAReplyInAnotherShapeWaitsForTheGapAndTheOwnersNotRightDoesNot() async throws {
        try writePeople([avery, sam])
        let store = PersonaStore(paths: paths)
        try store.save(persona(three, id: sam.id.rawValue))
        let saved = CoachPeople.read(paths: paths)
        let broken = ArchetypeStubModel(archetypes: [])
        let first = await runner(broken).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(first.requests, 1)
        XCTAssertEqual(first.archetypes, 0)
        XCTAssertNil(first.stopped, "the others still get theirs")
        let soon = await runner(broken, at: 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(soon.requests, 0, "one person once in 20 hours")
        let model = ArchetypeStubModel(archetypes: [good])
        let later = await runner(model, at: 21 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(later.archetypes, 1)

        // "Not right" an hour after it was written: the next run asks again, with the name refused.
        XCTAssertTrue(try store.refuseArchetype(of: sam.id.rawValue, saved: saved, now: t0.addingTimeInterval(40 * 86_400 + 22 * 3600)))
        XCTAssertNil(PersonaReads.archetype(of: sam.id.rawValue, paths: paths, saved: saved, answers: []))
        var next = good
        next["name"] = "The Planner"
        let asked = ArchetypeStubModel(archetypes: [next])
        let after = await runner(asked, at: 23 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(after.archetypes, 1)
        XCTAssertTrue(asked.users[0].contains("never use them: The Auditor"))
        XCTAssertEqual(PersonaReads.archetype(of: sam.id.rawValue, paths: paths, saved: saved, answers: [])?.name, "The Planner")

        // The second "Not right" in a row: no archetype, and no request, until the traits change.
        XCTAssertTrue(try store.refuseArchetype(of: sam.id.rawValue, saved: saved, now: t0.addingTimeInterval(40 * 86_400 + 24 * 3600)))
        let quiet = await runner(asked, at: 60 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(quiet.requests, 0)
        XCTAssertNil(PersonaReads.archetype(of: sam.id.rawValue, paths: paths, saved: saved, answers: []))
    }

    func testAnArchetypeThatTheCheckRefusedIsSavedEmptyAndNotAskedAgain() async throws {
        try writePeople([avery, sam])
        let store = PersonaStore(paths: paths)
        try store.save(persona(three, id: sam.id.rawValue))
        var bad = good
        bad["name"] = "The Micromanager"
        let model = ArchetypeStubModel(archetypes: [bad])
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(model.users.count, 2, "asked once more in the same run")
        XCTAssertEqual(report.requests, 1, "counted as the sentences are: one for the person")
        XCTAssertEqual(report.archetypes, 0)
        let saved = try XCTUnwrap(try store.load(sam.id.rawValue)?.archetype)
        XCTAssertTrue(saved.name.isEmpty)
        XCTAssertEqual(saved.refused?.count, 1)
        let later = await runner(model, at: 30 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(later.requests, 0)
    }

    func testTheOwnersHandDuringARequestWins() async throws {
        try writePeople([avery, sam])
        let store = PersonaStore(paths: paths)
        var p = persona(three, id: sam.id.rawValue)
        p.archetype = archetype(sam.id.rawValue, basis: ["order|answer_first"])
        try store.save(p)
        let saved = CoachPeople.read(paths: paths)
        var next = good
        next["name"] = "The Planner"
        let model = ArchetypeStubModel(archetypes: [next])
        let id = sam.id.rawValue, at = t0
        model.during = { _ = try? store.renameArchetype(of: id, to: "The Number Friend", saved: saved, now: at) }
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(report.requests, 1, "the basis changed: asked")
        XCTAssertEqual(report.archetypes, 0, "but the owner named it meanwhile")
        let kept = try XCTUnwrap(try store.load(id)?.archetype)
        XCTAssertEqual(kept.name, "The Number Friend")
        XCTAssertTrue(kept.ownerNamed)
    }

    func testAChangeOfAFileIsOneAtATime() throws {
        let saved = CoachPeople(people: [avery, sam])
        let store = PersonaStore(paths: paths)
        let id = sam.id.rawValue
        var p = persona(three, id: id)
        p.archetype = archetype(id)
        let before = p.evidence.count
        try store.save(p)
        // The runner's save of a call's moments and the owner's rename, 200 times each, on two threads.
        let rounds = 200, at = t0
        DispatchQueue.concurrentPerform(iterations: 2) { thread in
            for i in 0..<rounds {
                if thread == 0 {
                    PersonaStore.changing {
                        guard var own = (try? store.load(id)) ?? nil else { return }
                        own.evidence.append(PersonaTraitsTests.moment(100 + i, "trust", "track_record", call: "x\(i)"))
                        try? store.save(own)
                    }
                } else {
                    _ = try? store.renameArchetype(of: id, to: "The Friend \(i)", saved: saved, now: at)
                }
            }
        }
        let after = try XCTUnwrap(try store.load(id))
        XCTAssertEqual(after.evidence.count, before + rounds, "no moment lost to a rename")
        XCTAssertEqual(after.archetype?.name, "The Friend \(rounds - 1)", "and no rename lost to a save")
    }

    func testTheEstimateCountsAnArchetypeForAPersonWithThreeCalls() throws {
        try writePeople([avery, sam])
        func call(_ id: String, day: Int) throws {
            let start = t0.addingTimeInterval(Double(day) * 86_400)
            var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
            let filler = "We went through the lanes and the carriers and the schedule for the next quarter in some detail today."
            r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 5, text: "I propose we move the launch."),
                            Utterance(track: .them, speakerLabel: "A", start: 6, end: 30, text: "Compared with what? " + Array(repeating: filler, count: 4).joined(separator: " "))]
            try FileManager.default.createDirectory(at: paths.callDirectory(id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(id))
        }
        try call("c1", day: 1)
        try call("c2", day: 2)
        let two = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { Double($0 + $1) })
        XCTAssertEqual(two.requests, 3, "two calls and the sentences")
        try call("c3", day: 3)
        let threeCalls = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { Double($0 + $1) })
        XCTAssertEqual(threeCalls.requests, 5, "three calls, the sentences, and one small request for the archetype")
        XCTAssertEqual(threeCalls.output - two.output, PersonaRunner.extractOutputTokens + PersonaRunner.archetypeOutputTokens)
        XCTAssertLessThan(PersonaRunner.archetypeInputTokens, PersonaRunner.writeInputTokens, "an archetype request is small")
    }
}

/// Answers the persona step's three requests by their schema: a call's evidence, a person's sentences, and a
/// person's archetype (the replies in order, the last one again; none is a reply in another shape).
final class ArchetypeStubModel: LanguageModel, @unchecked Sendable {
    private var archetypes: [[String: Any]]
    private(set) var users: [String] = []
    private(set) var purposes: [UsageEvent.Purpose] = []
    private(set) var kinds: [String] = []
    /// Runs while an archetype's request is out: the owner's hand in the same seconds.
    var during: (() -> Void)?

    init(archetypes: [[String: Any]]) { self.archetypes = archetypes }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        let props = schema["properties"] as? [String: Any] ?? [:]
        let kind = props["evidence"] != nil ? "evidence" : props["name"] != nil ? "archetype" : "traits"
        users.append(user)
        purposes.append(purpose)
        kinds.append(kind)
        let out: [String: Any]
        switch kind {
        case "evidence": out = ["evidence": [[String: Any]]()]
        case "traits": out = ["traits": [[String: Any]]()]
        default:
            during?()
            guard let next = archetypes.first else { throw SummaryError.malformed }
            if archetypes.count > 1 { archetypes.removeFirst() }
            out = next
        }
        return try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: out))
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}

/// The archetype is the People job's: with a model of its own, the runner asks that model and prices it apart.
extension PersonaArchetypeTests {
    func testTheArchetypeIsAskedOfItsOwnModelWhenTheRunnerHasOne() async throws {
        try writePeople([avery, sam])
        try PersonaStore(paths: paths).save(persona(three, id: sam.id.rawValue))
        let small = ArchetypeStubModel(archetypes: [good]), people = ArchetypeStubModel(archetypes: [good])
        let now = PersonaTraitsTests.t0.addingTimeInterval(40 * 86_400)
        func runner() -> PersonaRunner {
            PersonaRunner(paths: paths, llm: small, owner: "Avery Webb", archetype: (people, { _, _ in 0.50 }), now: { now })
        }
        // The cap reads the price of the archetype's own model, not the small one's.
        let capped = await runner().run(since: nil, only: [], isLive: { false }, canSpend: { $0 < 0.10 }, price: { _, _ in 0.01 })
        XCTAssertEqual(capped.stopped, "the cap")
        XCTAssertTrue(people.users.isEmpty)
        let report = await runner().run(since: nil, only: [], isLive: { false }, canSpend: { $0 <= 0.50 }, price: { _, _ in 0.01 })
        XCTAssertEqual(report.archetypes, 1)
        XCTAssertEqual(people.kinds, ["archetype"])
        XCTAssertTrue(small.kinds.isEmpty, "the small model gets no archetype")
        XCTAssertEqual(try PersonaStore(paths: paths).load(sam.id.rawValue)?.archetype?.name, "The Auditor")
    }

    func testTheEstimatePricesTheArchetypesWithTheirOwnModel() throws {
        try writePeople([avery, sam])
        for (n, id) in ["c1", "c2", "c3"].enumerated() {
            let start = t0.addingTimeInterval(Double(n + 1) * 86_400)
            var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
            let filler = "We went through the lanes and the carriers and the schedule for the next quarter in some detail today."
            r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 5, text: "I propose we move the launch."),
                            Utterance(track: .them, speakerLabel: "A", start: 6, end: 30, text: "Compared with what? " + Array(repeating: filler, count: 4).joined(separator: " "))]
            try FileManager.default.createDirectory(at: paths.callDirectory(id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(id))
        }
        let one = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { Double($0 + $1) })
        let two = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { Double($0 + $1) }, archetypePrice: { Double($0 + $1) * 10 })
        XCTAssertEqual(two.requests, one.requests)
        XCTAssertEqual(two.input, one.input)
        let archetype = Double(PersonaRunner.archetypeInputTokens + PersonaRunner.archetypeOutputTokens)
        XCTAssertEqual(two.dollars - one.dollars, archetype * 9, accuracy: 0.001, "one archetype, at its own price")
        // A model can price a request by the length of its own prompt (Haiku 5.5), so each request is priced by
        // itself: never the tokens of all requests as one long prompt.
        let each = PersonaRunner.estimate(paths: paths, owner: "Avery Webb", since: nil, price: { _, _ in 1 })
        XCTAssertGreaterThan(each.requests, 2)
        XCTAssertEqual(each.dollars, Double(each.requests), accuracy: 0.001)
    }
}
