import XCTest
@testable import MossadCore

/// What the person page shows of a portrait: the dials, "You and <first name>", the archetype from the read, and
/// its chips. Real records and files; no model and no network.
final class PersonaPortraitPageTests: XCTestCase {
    private var world: PersonPageWorld!
    private let now = PersonPageWorld.now
    private let calendar = PersonPageWorld.calendar

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func page(_ id: String, personas: Bool = true, leaving: Set<String>? = nil, records: [CallRecord]? = nil) -> PersonPageData? {
        world.tools(personas: personas, leaving: leaving, records: records).personPage(id, calendar: calendar)
    }

    /// Sam's portrait from the read: order on the right (the counted habit says left), pace, which no habit knows,
    /// and nothing for detail, decision, risk, or objection.
    private func samPortrait() -> PersonaPortrait {
        PersonaPortrait(dials: [.init(dimension: "order", place: .leansRight, moments: [world.pointer("c1", "compare with")]),
                                .init(dimension: "pace", place: .left, moments: [PersonaPointer(callID: "c10", at: 30, line: "000000000000"), world.pointer("c0", "Go on")])],
                        chips: [.init(words: "Asks for the baseline", moments: [world.pointer("c4", "which quarter")]),
                                .init(words: "Names the risk first", moments: [PersonaPointer(callID: "c10", at: 30, line: "000000000000")])],
                        superpowerMoments: [world.pointer("c1", "compare with")], kryptoniteMoments: [], calls: 30, readUpdated: now, written: now)
    }

    private func save(_ portrait: PersonaPortrait?, archetype: PersonaArchetype? = nil, for id: String = "id-sam") throws {
        let store = PersonaStore(paths: world.paths)
        var file = try store.load(id) ?? Persona(person: id, updated: now)
        file.portrait = portrait
        if let archetype { file.archetype = archetype }
        try store.save(file)
    }

    private func fromRead() -> PersonaArchetype {
        PersonaArchetype(name: "The Baseline Keeper", line: "Sam wants to know what a number was measured against.", superpower: "Finds the missing baseline.",
                         kryptonite: "A claim with no source.", symbol: "ruler", written: now, fromRead: true)
    }

    // MARK: The dials, pure

    func testAPortraitsPlaceWinsAndTheCountedHabitsFillTheGaps() throws {
        let portrait = PersonaPortrait(dials: [.init(dimension: "order", place: .right), .init(dimension: "risk", place: .middle)], calls: 6, readUpdated: now, written: now)
        let mine = PersonaPortrait(dials: [.init(dimension: "order", place: .leansLeft), .init(dimension: "pace", place: .right)], calls: 40, readUpdated: now, written: now)
        let link = URL(string: "mossad://call/c1?t=4")
        let dials = PersonaDials.make(person: [], owner: [], oneOnOne: true, portrait: portrait, ownerPortrait: mine, link: { $0.dimension == "order" ? link : nil })
        XCTAssertEqual(dials.map(\.id), ["order", "detail", "decision", "risk", "objection", "pace"])
        let order = try XCTUnwrap(dials.first)
        XCTAssertEqual([order.person, order.owner], [0.88, 0.31])
        XCTAssertEqual(order.leans, .right)
        XCTAssertEqual(order.link, link)
        XCTAssertNil(order.traitID)
        let risk = dials[3]
        XCTAssertEqual(risk.person, 0.5)
        XCTAssertNil(risk.leans, "the middle leans to no side")
        XCTAssertNil(risk.link)
        XCTAssertNil(dials[1].person, "nothing known: no dot")
        XCTAssertEqual([dials[5].person, dials[5].owner], [nil, 0.88], "the owner's ring alone")
    }

    // MARK: The pairs, pure

    func testThePairsFromTwoPlacesUseTheFixedSentences() {
        let rows = PersonaPairs.rows(person: [.order: .left, .decision: .leansRight, .objection: .left, .risk: .middle, .pace: .right],
                                     owner: [.order: .leansRight, .decision: .right, .objection: .leansLeft, .risk: .left, .detail: .left], first: "Sam")
        XCTAssertEqual(rows.map(\.kind), [.differs, .matches, .matches])
        XCTAssertEqual(rows.map(\.text), ["You open with the path. Sam asks for the answer first.", "You both take time to decide.", "You both say no plainly."])
        XCTAssertEqual(rows.first?.tip, "Say your answer in one sentence, then give the path.")
        XCTAssertFalse(rows.contains { $0.dimension == .risk }, "the middle on either side gives no row")
        XCTAssertFalse(rows.contains { $0.dimension == .pace || $0.dimension == .detail }, "a place of one of the two alone gives no row")
    }

    func testEachEndOfADialHasItsWordsForBothAndForADifference() {
        for spec in PersonaDials.specs {
            let ends = PersonaPairs.ends[spec.dimension]
            XCTAssertTrue(spec.leftValues.contains(ends?.left ?? ""), spec.left)
            XCTAssertTrue(spec.rightValues.contains(ends?.right ?? ""), spec.right)
            for (mine, theirs) in [(PersonaPortrait.Place.left, PersonaPortrait.Place.right), (.right, .left), (.left, .left), (.right, .right)] {
                let rows = PersonaPairs.rows(person: [spec.dimension: theirs], owner: [spec.dimension: mine], first: "Sam")
                XCTAssertEqual(rows.count, 1, "\(spec.dimension) \(mine) \(theirs)")
                XCTAssertEqual(rows.first?.kind, mine == theirs ? .matches : .differs)
            }
        }
    }

    func testAPlacedDimensionIsNeverReadFromTheCountedHabitsToo() {
        // Counted: both put the answer first. The portrait places Sam on the other side.
        func traits(_ person: String, owner: Bool) -> [PersonaTrait] {
            var p = Persona(person: person, updated: PersonaTraitsTests.t0)
            p.evidence = (0..<6).map { PersonaTraitsTests.moment($0 * 3 + 1, "order", "answer_first") }
            p.texts["\(person)|order|answer_first|any"] = PersonaText(statement: "Sam asks for the answer before the reasons.", soDoThis: "Open with the answer.",
                                                                   rating: .medium, written: PersonaTraitsTests.t0, calls: 6, counter: 0)
            return PersonaTraits.build(p, answers: [], needsText: !owner)
        }
        let sam = traits("p", owner: false), me = traits("o", owner: true)
        XCTAssertEqual(PersonaPairs.rows(person: sam, owner: me, first: "Sam").map(\.text), ["You both put the answer first."])
        let portrait = PersonaPortrait(dials: [.init(dimension: "order", place: .right)], calls: 6, readUpdated: now, written: now)
        let sides = PersonaDials.sides(person: sam, owner: me, oneOnOne: true, portrait: portrait, ownerPortrait: nil)
        XCTAssertEqual(sides, [.order: PersonaPairs.Sides(person: .init(side: .right), owner: .init(side: .left))])
        XCTAssertEqual(PersonaPairs.rows(person: sam, owner: me, first: "Sam", sides: sides).map(\.text),
                       ["You open with the answer. Sam asks for the path before the answer."])
    }

    // MARK: The page

    func testThePageShowsThePortraitOfAPersonWithARead() throws {
        try save(samPortrait(), archetype: fromRead())
        // The owner's own places: risk, which no habit of the owner knows, and order against the counted habit.
        try save(PersonaPortrait(dials: [.init(dimension: "risk", place: .leansLeft), .init(dimension: "order", place: .left)], calls: 40, readUpdated: now, written: now),
                 for: "id-owner")
        let p = try XCTUnwrap(page("id-sam"))

        XCTAssertEqual(p.archetype?.name, "The Baseline Keeper")
        XCTAssertEqual(p.archetypeCalls, 30, "the read's calls")
        XCTAssertEqual(p.archetypeChips.map(\.words), ["Asks for the baseline", "Names the risk first"])
        XCTAssertEqual(p.archetypeChips.map(\.calls), [nil, nil])
        XCTAssertNil(p.archetypeChips[0].callsText)
        let quarter = world.pointer("c4", "which quarter")
        XCTAssertEqual(p.archetypeChips[0].link, quarter.link)
        XCTAssertNil(p.archetypeChips[1].link, "a moment whose line is gone is no proof; the chip stays")

        let dials = Dictionary(uniqueKeysWithValues: p.dials.map { ($0.id, $0) })
        let order = try XCTUnwrap(dials["order"])
        XCTAssertEqual([order.person, order.owner], [0.69, 0.12], "both from the portraits, over the counted habits")
        XCTAssertEqual(order.leans, .right)
        XCTAssertEqual(order.link, world.pointer("c1", "compare with").link)
        XCTAssertNil(order.traitID)
        let pace = try XCTUnwrap(dials["pace"])
        XCTAssertEqual(pace.person, 0.12)
        XCTAssertEqual(pace.link, world.pointer("c0", "Go on").link, "the first moment that still resolves")
        let detail = try XCTUnwrap(dials["detail"])
        XCTAssertNotNil(detail.person, "the counted habit fills in")
        XCTAssertEqual(detail.traitID, "id-sam|detail|detail_first|any")
        XCTAssertNil(detail.link)
        let risk = try XCTUnwrap(dials["risk"])
        XCTAssertEqual(risk.owner, 0.31, "the owner's ring from the owner's own portrait")
        XCTAssertNotNil(risk.person)
        XCTAssertNotNil(dials["decision"]?.owner, "the owner's counted habit where the portrait says nothing")

        // "You and Sam": order from the two places, risk from Sam's counted side and the owner's place, the rest counted.
        XCTAssertEqual(p.pairs.map(\.text), ["You open with the answer. Sam asks for the path before the answer.",
                                             "You look at the upside first. Sam asks first what can go wrong.",
                                             "You decide in the room. Sam asks for time to decide."])
    }

    func testAPortraitShowsOnlyWhereTheReadShows() throws {
        // Lou is over the bar with no read yet: a portrait in the file shows nothing.
        try save(PersonaPortrait(dials: [.init(dimension: "order", place: .left)], chips: [.init(words: "Asks why")], calls: 6, readUpdated: now, written: now),
                 archetype: fromRead(), for: "id-lou")
        let lou = try XCTUnwrap(page("id-lou"))
        XCTAssertNil(lou.read)
        XCTAssertNil(lou.archetype)
        XCTAssertTrue(lou.archetypeChips.isEmpty)
        XCTAssertTrue(lou.dials.isEmpty)
        XCTAssertTrue(lou.pairs.isEmpty)

        // With the reads off for this place, nothing of Sam's.
        try save(samPortrait(), archetype: fromRead())
        let off = try XCTUnwrap(page("id-sam", personas: false))
        XCTAssertNil(off.archetype)
        XCTAssertTrue(off.dials.isEmpty)
        XCTAssertTrue(off.archetypeChips.isEmpty)
    }

    func testNotRightOnAPointTakesTheDialTheChipAndTheTileThatStandOnItOffThePage() throws {
        let read = world.samRead
        let baseline = PersonPageData.id(of: read.sections[0].points[0]), risk = PersonPageData.id(of: read.sections[0].points[1])
        // Pace, which no counted habit knows, the second chip, and the Kryptonite tile stand on the risk point alone.
        try save(PersonaPortrait(dials: [.init(dimension: "order", place: .leansRight, moments: [world.pointer("c1", "compare with")], points: [baseline, risk]),
                                         .init(dimension: "pace", place: .left, moments: [world.pointer("c0", "slips a month")], points: [risk])],
                                 chips: [.init(words: "Asks for the baseline", moments: [world.pointer("c4", "which quarter")], points: [baseline]),
                                         .init(words: "Names the risk first", moments: [world.pointer("c3", "breaks first")], points: [risk])],
                                 superpowerMoments: [world.pointer("c1", "compare with")], kryptoniteMoments: [world.pointer("c0", "slips a month")],
                                 superpowerPoints: [baseline], kryptonitePoints: [risk], calls: 30, readUpdated: now, written: now), archetype: fromRead())
        var p = try XCTUnwrap(page("id-sam"))
        XCTAssertEqual(p.dials.first { $0.id == "pace" }?.person, 0.12)
        XCTAssertEqual(p.archetypeChips.map(\.words), ["Asks for the baseline", "Names the risk first"])
        XCTAssertEqual(p.archetype?.kryptonite, "A claim with no source.")

        var coach = try CoachProfile.load(from: world.paths.coach)
        XCTAssertTrue(coach.notRight(point: risk, of: "Sam Carter", people: CoachPeople(people: world.people), now: now))
        try coach.save(to: world.paths.coach)
        XCTAssertEqual(CoachProfile.peek(in: world.paths.coach).people["Sam Carter"]?.brief?.updated, read.updated, "the read's date did not change")

        p = try XCTUnwrap(page("id-sam"))
        XCTAssertNotNil(p.read)
        XCTAssertNil(p.dials.first { $0.id == "pace" }?.person, "the dial that stood on the point is gone at once")
        XCTAssertEqual(p.dials.first { $0.id == "order" }?.person, 0.69, "a dial with another point that stands stays")
        XCTAssertEqual(p.archetypeChips.map(\.words), ["Asks for the baseline"])
        XCTAssertEqual(p.archetype?.name, "The Baseline Keeper")
        XCTAssertEqual(p.archetype?.superpower, "Finds the missing baseline.")
        XCTAssertEqual(p.archetype?.kryptonite, "", "a tile whose point is gone is empty")
        let text = world.tools().run("read_person", input: ["person": "id-sam"])
        XCTAssertTrue(text.contains("Superpower: Finds the missing baseline."), text)
        XCTAssertFalse(text.contains("Kryptonite"), text)
        XCTAssertFalse(text.contains("Names the risk first"), text)
    }

    func testAMomentOfAMeetingThatIsGoneIsNoProof() throws {
        try save(samPortrait(), archetype: fromRead())
        let p = try XCTUnwrap(page("id-sam", records: world.records.filter { !["c1", "c4"].contains($0.id) }))
        XCTAssertEqual(p.archetypeChips.map(\.words), ["Asks for the baseline", "Names the risk first"])
        XCTAssertEqual(p.archetypeChips.map(\.link), [nil, nil])
        let order = try XCTUnwrap(p.dials.first)
        XCTAssertEqual(order.person, 0.69, "the dial still shows")
        XCTAssertNil(order.link)
    }

    func testACountedArchetypeKeepsItsCountedChips() throws {
        // The portrait's dials are there, and the archetype is still the counted one (the portrait's was refused).
        try save(samPortrait())
        let p = try XCTUnwrap(page("id-sam"))
        XCTAssertEqual(p.archetype?.name, "The Auditor")
        XCTAssertEqual(p.archetypeChips.map(\.words), ["Needs numbers", "Downside first", "Asks for time"])
        XCTAssertEqual(p.archetypeChips.map(\.calls), [9, 6, 6])
        XCTAssertEqual(p.archetypeCalls, 9)
        XCTAssertEqual(p.dials.first?.person, 0.69)
    }

    // MARK: The tool

    func testReadPersonSaysThePortraitInWords() throws {
        try save(samPortrait(), archetype: fromRead())
        let text = world.tools().run("read_person", input: ["person": "id-sam"])
        XCTAssertTrue(text.contains("How Sam works (the coach's archetype, from 30 calls): The Baseline Keeper. Sam wants to know what a number was measured against."), text)
        XCTAssertTrue(text.contains("Stands on: Asks for the baseline, Names the risk first\n"), text)
        XCTAssertTrue(text.contains("Style, from Sam's own moments:\n- Leans to: path first, not answer first\n"), text)
        XCTAssertTrue(text.contains("- Leans to: short turns, not long turns"), text)
    }
}
