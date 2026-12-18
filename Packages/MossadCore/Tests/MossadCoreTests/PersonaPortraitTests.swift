import XCTest
@testable import MossadCore

/// The portrait's data: what a file keeps, what an older file reads as, and what goes with a call.
final class PersonaPortraitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func moment(_ call: String, _ at: TimeInterval = 10) -> PersonaPointer { PersonaPointer(callID: call, at: at, line: "abc123abc123") }

    private func portrait() -> PersonaPortrait {
        PersonaPortrait(dials: [.init(dimension: "order", place: .left, moments: [moment("c1"), moment("c2")]),
                                .init(dimension: "risk", place: .leansRight, moments: [moment("c2")])],
                        chips: [.init(words: "Asks for the number", moments: [moment("c1")])],
                        superpowerMoments: [moment("c1")], kryptoniteMoments: [moment("c3")], calls: 9, readUpdated: now, written: now)
    }

    // MARK: The places

    func testEachPlaceHasItsSpotAndItsSide() {
        XCTAssertEqual(PersonaPortrait.Place.allCases.map(\.at), [0.12, 0.31, 0.5, 0.69, 0.88])
        XCTAssertEqual(PersonaPortrait.Place.allCases.map(\.side), [.left, .left, nil, .right, .right])
    }

    func testAPlaceReadsAsAModelWritesIt() {
        XCTAssertEqual(PersonaPortrait.Place.read("leansLeft"), .leansLeft)
        XCTAssertEqual(PersonaPortrait.Place.read("leans_left"), .leansLeft)
        XCTAssertEqual(PersonaPortrait.Place.read(" Leans Right "), .leansRight)
        XCTAssertEqual(PersonaPortrait.Place.read("MIDDLE"), .middle)
        XCTAssertNil(PersonaPortrait.Place.read("unknown"))
        XCTAssertNil(PersonaPortrait.Place.read(""))
    }

    // MARK: The limits

    func testAPortraitKeepsOneDialForADimensionAndThreeOfEachList() {
        let many = (0..<5).map { moment("c\($0)") }
        let p = PersonaPortrait(dials: [.init(dimension: "order", place: .left, moments: many), .init(dimension: "order", place: .right, moments: []),
                                        .init(dimension: "mood", place: .left, moments: [])],
                                chips: (0..<5).map { .init(words: "Chip \($0)", moments: many) } + [.init(words: "  ", moments: [])],
                                superpowerMoments: many, kryptoniteMoments: many, calls: 3, readUpdated: now, written: now)
        XCTAssertEqual(p.dials.map(\.dimension), ["order"], "the first of a dimension, and only a dimension of the dials")
        XCTAssertEqual(p.dials.first?.place, .left)
        XCTAssertEqual(p.dials.first?.moments.count, 3)
        XCTAssertEqual(p.chips.map(\.words), ["Chip 0", "Chip 1", "Chip 2"])
        XCTAssertEqual(p.chips.first?.moments.count, 3)
        XCTAssertEqual([p.superpowerMoments.count, p.kryptoniteMoments.count], [3, 3])
    }

    // MARK: The files

    func testAPersonaFileKeepsItsPortrait() throws {
        var persona = Persona(person: "id-sam", updated: now)
        persona.portrait = portrait()
        persona.archetype = PersonaArchetype(name: "The Auditor", line: "L", superpower: "S", kryptonite: "K", written: now, fromRead: true)
        let back = try JSONDecoder.coach.decode(Persona.self, from: JSONEncoder.coach.encode(persona))
        XCTAssertEqual(back, persona)
        XCTAssertEqual(back.archetype?.fromRead, true)
        XCTAssertFalse(back.isBare)
        var only = Persona(person: "id-owner", updated: now)
        only.portrait = portrait()
        XCTAssertFalse(only.isBare, "the owner's file may hold the dials alone")
    }

    func testAnOlderFileReadsWithNoPortrait() throws {
        let old = #"{"version":1,"person":"id-sam","evidence":[],"texts":{},"updated":"2026-12-01T10:00:00Z","#
            + #""archetype":{"name":"The Auditor","line":"L","superpower":"S","kryptonite":"K","written":"2026-12-01T10:00:00Z","traits":["id-sam|order|answer_first|any"]}}"#
        let persona = try JSONDecoder.coach.decode(Persona.self, from: Data(old.utf8))
        XCTAssertNil(persona.portrait)
        XCTAssertEqual(persona.archetype?.name, "The Auditor")
        XCTAssertEqual(persona.archetype?.fromRead, false)
    }

    func testAPartOfALaterShapeIsLeftOutAndTheRestStays() throws {
        let later = #"{"version":1,"person":"id-sam","updated":"2026-12-01T10:00:00Z","portrait":{"dials":[{"dimension":"order","place":"farLeft","moments":[]},"#
            + #"{"dimension":"risk","place":"right","moments":[]}],"chips":[{"words":"Asks why"}],"calls":4,"#
            + #""readUpdated":"2026-12-01T10:00:00Z","written":"2026-12-01T10:00:00Z"}}"#
        let p = try XCTUnwrap(JSONDecoder.coach.decode(Persona.self, from: Data(later.utf8)).portrait)
        XCTAssertEqual(p.dials.map(\.dimension), ["risk"])
        XCTAssertEqual(p.chips.map(\.words), ["Asks why"])
        XCTAssertEqual(p.calls, 4)
    }

    // MARK: The points of the read that an item stands on

    func testAnItemGoesWhenEachPointItStandsOnLeftTheRead() {
        let p = PersonaPortrait(dials: [.init(dimension: "order", place: .left, moments: [moment("c1")], points: ["r1"]),
                                        .init(dimension: "risk", place: .right, points: ["r2", "r3"]),
                                        .init(dimension: "detail", place: .right, points: ["r2"]),
                                        .init(dimension: "pace", place: .left)],
                                chips: [.init(words: "Names the risk first", points: ["r2"]), .init(words: "Asks why"), .init(words: "Checks the date", points: ["r3"])],
                                superpowerMoments: [moment("c1")], kryptoniteMoments: [moment("c3")], superpowerPoints: ["r1"], kryptonitePoints: ["r2"],
                                calls: 9, readUpdated: now, written: now)
        XCTAssertFalse(p.isStale(read: ["r1", "r2", "r3"]))
        let read: Set<String> = ["r1", "r3"]
        XCTAssertTrue(p.isStale(read: read))
        let shown = p.standing(on: read)
        XCTAssertEqual(shown.dials.map(\.dimension), ["order", "risk", "pace"], "one point of two still stands; ids that are not known say nothing")
        XCTAssertEqual(shown.chips.map(\.words), ["Asks why", "Checks the date"])
        XCTAssertFalse(shown.superpowerGone(read: read))
        XCTAssertEqual(shown.superpowerMoments.count, 1)
        XCTAssertTrue(p.kryptoniteGone(read: read))
        XCTAssertEqual(shown.kryptoniteMoments, [], "a tile whose point is gone keeps no proof")
        XCTAssertFalse(shown.isStale(read: read) && !shown.kryptoniteGone(read: read), "what is left stands")
        XCTAssertFalse(portrait().isStale(read: []), "a portrait of before the ids is never stale by them")
        XCTAssertEqual(portrait().standing(on: []), portrait())
    }

    func testTheReadsPointsAreTheHeadlineAndEachPointByItsOwnID() {
        var named = PersonBrief.Point(text: "Sam asks for the date.", moments: [])
        named.id = "own-id"
        let brief = PersonBrief(headline: "Sam checks first.", sections: [PersonBrief.Section(title: "T", points: [named, PersonBrief.Point(text: "Sam decides late.", moments: [])])],
                                calls: 6, updated: now)
        XCTAssertEqual(brief.pointIDs, [PersonBrief.Point.id(of: "Sam checks first."), "own-id", PersonBrief.Point.id(of: "Sam decides late.")])
        XCTAssertEqual(PersonBrief(headline: "", sections: [], calls: 0, updated: now).pointIDs, [])
    }

    func testAFileKeepsThePointsAndAnOlderFileHasNone() throws {
        var persona = Persona(person: "id-sam", updated: now)
        persona.portrait = PersonaPortrait(dials: [.init(dimension: "order", place: .left, points: ["r1"])], chips: [.init(words: "Asks why", points: ["r2"])],
                                           superpowerPoints: ["r1"], kryptonitePoints: ["r3"], calls: 9, readUpdated: now, written: now)
        let back = try JSONDecoder.coach.decode(Persona.self, from: JSONEncoder.coach.encode(persona))
        XCTAssertEqual(back, persona)
        XCTAssertEqual(back.portrait?.dials.first?.points, ["r1"])
        XCTAssertEqual(back.portrait?.kryptonitePoints, ["r3"])
        var old = Persona(person: "id-sam", updated: now)
        old.portrait = portrait()
        let text = String(decoding: try JSONEncoder.coach.encode(old), as: UTF8.self)
        XCTAssertFalse(text.contains("oints"), "no id, no key: the file of before")
        let older = try XCTUnwrap(JSONDecoder.coach.decode(Persona.self, from: Data(text.utf8)).portrait)
        XCTAssertNil(older.dials.first?.points)
        XCTAssertNil(older.superpowerPoints)
    }

    // MARK: A call that goes

    func testACallTakesItsMomentsOutOfAPortrait() {
        var p = portrait()
        XCTAssertTrue(p.forget(callID: "c1"))
        XCTAssertEqual(p.dials.map(\.moments.count), [1, 1], "a dial stays, with one proof fewer")
        XCTAssertEqual(p.chips.first?.moments, [])
        XCTAssertEqual(p.chips.first?.words, "Asks for the number")
        XCTAssertEqual(p.superpowerMoments, [])
        XCTAssertEqual(p.kryptoniteMoments.count, 1)
        XCTAssertFalse(p.forget(callID: "c1"))
        XCTAssertFalse(p.forget(callID: "c9"))
    }

    func testTheStoreForgetsACallInEachPortrait() throws {
        let store = PersonaStore(directory: tempDirectory())
        var sam = Persona(person: "id-sam", updated: now)
        sam.portrait = portrait()
        try store.save(sam)
        // The owner's file holds dials only, and no evidence of that call.
        var owner = Persona(person: "id-owner", updated: now)
        owner.portrait = PersonaPortrait(dials: [.init(dimension: "order", place: .right, moments: [moment("c1"), moment("c4")])], calls: 20, readUpdated: now, written: now)
        try store.save(owner)
        var other = Persona(person: "id-ana", updated: now)
        other.portrait = PersonaPortrait(dials: [.init(dimension: "pace", place: .left, moments: [moment("c7")])], calls: 5, readUpdated: now, written: now)
        try store.save(other)

        store.forget(callID: "c1", at: now.addingTimeInterval(60))
        let after = try XCTUnwrap(store.load("id-sam"))
        XCTAssertEqual(after.portrait?.dials.first?.moments, [moment("c2")])
        XCTAssertEqual(after.portrait?.superpowerMoments, [])
        XCTAssertEqual(after.updated, now, "a proof fewer is no new evidence: the copy for the phone does not change")
        XCTAssertEqual(try store.load("id-owner")?.portrait?.dials.first?.moments, [moment("c4")])
        XCTAssertEqual(try store.load("id-ana"), other)
    }

    func testAMergedPersonReadsThePortraitOfTheirOwnFileElseTheNewest() throws {
        let store = PersonaStore(directory: tempDirectory())
        var old = PersonPageWorld.person("id-old", "S. Carter")
        var sam = PersonPageWorld.person("id-sam", "Sam Carter")
        old.mergedInto = sam.id
        sam.mergedFrom = [old.id]
        let saved = CoachPeople(people: [sam, old])
        var taken = Persona(person: old.id.rawValue, updated: now)
        taken.portrait = portrait()
        try store.save(taken)
        XCTAssertEqual(store.persona(of: sam.id.rawValue, saved: saved)?.portrait, taken.portrait)
        var own = Persona(person: sam.id.rawValue, updated: now)
        own.portrait = PersonaPortrait(dials: [], calls: 2, readUpdated: now, written: now.addingTimeInterval(-900))
        try store.save(own)
        XCTAssertEqual(store.persona(of: sam.id.rawValue, saved: saved)?.portrait?.calls, 2, "the person's own file first")
    }

    // MARK: The archetype from the read

    /// Sam with two counted habits that show, in two dimensions: eligible for a counted archetype.
    private func counted() -> Persona {
        var p = Persona(person: "p", updated: PersonaTraitsTests.t0)
        for (dimension, value, s) in [("order", "answer_first", "Sam asks for the answer before the reasons."), ("risk", "downside_first", "Sam asks what can go wrong before the gain.")] {
            p.evidence += (0..<6).map { PersonaTraitsTests.moment($0 * 3 + 1, dimension, value) }
            p.texts["p|\(dimension)|\(value)|any"] = PersonaText(statement: s, soDoThis: "Do it.", rating: .medium, written: PersonaTraitsTests.t0, calls: 6, counter: 0)
        }
        return p
    }

    private func fromRead(name: String = "The Auditor") -> PersonaArchetype {
        PersonaArchetype(name: name, line: "Sam checks the number before the story.", superpower: "S", kryptonite: "K", written: now, fromRead: true)
    }

    func testAnArchetypeFromTheReadShowsWithNoCountedHabit() {
        var p = Persona(person: "p", updated: now)
        p.archetype = fromRead()
        XCTAssertEqual(PersonaArchetype.shown(p, traits: [])?.name, "The Auditor")
        p.archetype?.refusals = PersonaArchetype.maxRefusals
        XCTAssertNil(PersonaArchetype.shown(p, traits: []), "refused twice")
        p.archetype = fromRead()
        p.archetype?.refused = ["privacy: health"]
        XCTAssertNil(PersonaArchetype.shown(p, traits: []), "the check refused it")
        p.archetype = fromRead(name: "")
        XCTAssertNil(PersonaArchetype.shown(p, traits: []))
        // A counted one still needs its habits.
        p.archetype = PersonaArchetype(name: "The Auditor", line: "L", superpower: "S", kryptonite: "K", written: now)
        XCTAssertNil(PersonaArchetype.shown(p, traits: []))
    }

    func testTheCountedHabitsAskForNoArchetypeOfAPersonWithARead() {
        let p = counted()
        let traits = PersonaTraits.build(p, answers: [])
        XCTAssertTrue(PersonaArchetype.needsWrite(current: nil, traits: traits))
        XCTAssertFalse(PersonaArchetype.needsWrite(current: nil, traits: traits, hasRead: true), "the portrait writes it from the read")
        XCTAssertFalse(PersonaArchetype.needsWrite(current: fromRead(), traits: traits), "one from the read is never written over")
        var refused = fromRead()
        refused.refuse(now: now)
        XCTAssertTrue(refused.fromRead, "\"Not right\" keeps where it came from")
        XCTAssertTrue(refused.waitsForName)
        XCTAssertFalse(PersonaArchetype.needsWrite(current: refused, traits: traits), "another name comes from the read too")
    }

    // MARK: The synced copy

    func testTheCopyForThePhoneHoldsNoPortraitAndNoArchetype() throws {
        var persona = Persona(person: "id-sam", updated: now)
        persona.portrait = portrait()
        persona.archetype = PersonaArchetype(name: "The Auditor", line: "L", superpower: "S", kryptonite: "K", written: now, fromRead: true)
        let summary = try XCTUnwrap(PersonaSummary.make(persona, answers: [], name: "Sam Carter"))
        let text = String(decoding: try JSONEncoder.coach.encode(summary), as: UTF8.self)
        for word in ["portrait", "archetype", "Auditor", "dials", "chips", "fromRead"] { XCTAssertFalse(text.contains(word), word) }
    }
}
