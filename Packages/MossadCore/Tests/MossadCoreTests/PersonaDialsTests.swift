import XCTest
@testable import MossadCore

/// The Style dials: six fixed pairs of opposite values, a dot for the person and a ring for the owner.
final class PersonaDialsTests: XCTestCase {
    static func moments(_ dimension: String, _ value: String, days: [Int], setting: PersonaSetting = .group,
                        strength: PersonaEvidence.Strength = .clear) -> [PersonaEvidence] {
        days.map { PersonaTraitsTests.moment($0, dimension, value, call: "\(value)-\($0)-\(setting.rawValue)", strength: strength, setting: setting) }
    }

    static func trait(_ dimension: String, _ value: String, days: [Int], person: String = "p1", state: PersonaTrait.State = .shown,
                      condition: PersonaSetting? = nil, setting: PersonaSetting = .group, strength: PersonaEvidence.Strength = .clear,
                      confidence: Double = 0.8, counter: [PersonaEvidence] = []) -> PersonaTrait {
        let support = moments(dimension, value, days: days, setting: setting, strength: strength)
        return PersonaTrait(id: PersonaTrait.id(person: person, dimension: dimension, value: value, condition: condition), person: person, dimension: dimension,
                            value: value, condition: condition, support: support, counter: counter, supportDays: Double(days.count), counterDays: 0, text: nil,
                            answer: nil, confidence: confidence, state: state)
    }

    private func trait(_ dimension: String, _ value: String, days: [Int], state: PersonaTrait.State = .shown, condition: PersonaSetting? = nil,
                       setting: PersonaSetting = .group, strength: PersonaEvidence.Strength = .clear, confidence: Double = 0.8,
                       counter: [PersonaEvidence] = []) -> PersonaTrait {
        Self.trait(dimension, value, days: days, state: state, condition: condition, setting: setting, strength: strength, confidence: confidence, counter: counter)
    }

    private func dial(_ id: String, person: [PersonaTrait], owner: [PersonaTrait] = [], oneOnOne: Bool = false) throws -> PersonaDial {
        try XCTUnwrap(PersonaDials.make(person: person, owner: owner, oneOnOne: oneOnOne).first { $0.id == id })
    }

    func testAlwaysTheSixDialsOfTheTableInOrder() {
        let dials = PersonaDials.make(person: [], owner: [], oneOnOne: false)
        XCTAssertEqual(dials.map(\.id), ["order", "detail", "decision", "risk", "objection", "pace"])
        XCTAssertEqual(dials.map(\.left), ["Answer first", "Big picture", "Decides in the room", "Upside first", "Says no plainly", "Short turns"])
        XCTAssertEqual(dials.map(\.right), ["Path first", "Detail", "Takes time", "Downside first", "Says no later", "Long turns"])
        for d in dials {
            XCTAssertNil(d.person, "no proof: no dot")
            XCTAssertNil(d.owner)
            XCTAssertNil(d.leans)
            XCTAssertNil(d.traitID)
        }
    }

    func testAllOnOneSideIsTwelvePercentFromThatEnd() throws {
        let left = trait("order", "answer_first", days: [1, 5, 9])
        let d = try dial("order", person: [left])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
        XCTAssertEqual(d.leans, .left)
        XCTAssertEqual(d.traitID, left.id)
        let right = trait("detail", "detail_first", days: [1, 5, 9])
        let r = try dial("detail", person: [right])
        XCTAssertEqual(try XCTUnwrap(r.person), 0.88, accuracy: 1e-9)
        XCTAssertEqual(r.leans, .right)
    }

    func testAnEvenSplitIsTheMiddleAndLeansNowhere() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5]), trait("order", "path_first", days: [1, 5], state: .candidate)])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.5, accuracy: 1e-9)
        XCTAssertNil(d.leans)
        XCTAssertEqual(d.traitID, "p1|order|answer_first|any", "the shown side is the one to open")
    }

    func testTheDotLeansToTheStrongerWeight() throws {
        let d = try dial("risk", person: [trait("risk", "downside_first", days: [1, 5, 9]), trait("risk", "upside_first", days: [3], state: .hidden)])
        // 3 days against 1: a quarter from the left, on the right side.
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12 + 0.76 * 0.75, accuracy: 0.01)
        XCTAssertEqual(d.leans, .right)
        XCTAssertEqual(d.traitID, "p1|risk|downside_first|any")
    }

    func testNoDotWithoutAShownSide() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9], state: .candidate)])
        XCTAssertNil(d.person)
        XCTAssertNil(d.leans)
        XCTAssertNil(d.traitID)
        let confirmed = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9], state: .confirmed)])
        XCTAssertNotNil(confirmed.person)
    }

    func testOlderDaysWeighLessByTheTraitsOwnHalfLife() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [0]), trait("order", "path_first", days: [365])])
        // The left day is a year older than the newest moment: it weighs one half.
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12 + 0.76 * (1 / 1.5), accuracy: 1e-6)
        XCTAssertEqual(d.leans, .right)
    }

    func testAWeakDayWeighsHalf() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [4]), trait("order", "path_first", days: [4], state: .hidden, strength: .weak)])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12 + 0.76 * (1.0 / 3.0), accuracy: 1e-9)
    }

    func testTheObjectionDialPutsBothLaterWaysOnTheRight() throws {
        let d = try dial("objection", person: [trait("objection", "direct", days: [1, 2], state: .hidden),
                                               trait("objection", "silent_then_later", days: [3, 4]),
                                               trait("objection", "by_question", days: [5, 6], state: .candidate),
                                               trait("objection", "own_numbers", days: [7, 8, 9, 10])])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12 + 0.76 * (4.0 / 6.0), accuracy: 0.01, "own numbers is on neither side")
        XCTAssertEqual(d.leans, .right)
        XCTAssertEqual(d.traitID, "p1|objection|silent_then_later|any")
    }

    func testThePaceDialUsesShortAgainstLongTurnsWhichCodeMeasures() throws {
        // Pace is never `.shown`: code measures it. Three days at the show number count as known.
        let d = try dial("pace", person: [trait("pace", "short_turns", days: [1, 5, 9], state: .hidden, confidence: 0.75),
                                          trait("pace", "cuts_in", days: [2, 3, 4, 6], state: .hidden, confidence: 0.9)])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
        XCTAssertNil(d.traitID, "the Knowledge tab shows no trait of the pace: the dot is no button")
        // The owner confirmed the pace: now the tab shows it, and the dot opens it.
        let confirmed = try dial("pace", person: [trait("pace", "short_turns", days: [1, 5, 9], state: .confirmed, confidence: 0.75)])
        XCTAssertEqual(confirmed.traitID, "p1|pace|short_turns|any")
        let weak = try dial("pace", person: [trait("pace", "short_turns", days: [1, 5], state: .hidden, confidence: 0.75)])
        XCTAssertNil(weak.person, "two days are not enough")
        let low = try dial("pace", person: [trait("pace", "short_turns", days: [1, 5, 9], state: .hidden, confidence: 0.6)])
        XCTAssertNil(low.person)
        let refused = try dial("pace", person: [trait("pace", "short_turns", days: [1, 5, 9], state: .rejected, confidence: 0.9)])
        XCTAssertNil(refused.person)
    }

    func testARejectedSideAddsNothing() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9]), trait("order", "path_first", days: [2, 3, 4, 6], state: .rejected)])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
    }

    func testAOneOnOneTraitIsUsedOnAOneOnOnePersonAndSaysSo() throws {
        let traits = [trait("order", "answer_first", days: [1, 5, 9], condition: .oneOnOne, setting: .oneOnOne),
                      trait("order", "path_first", days: [2, 3, 4, 6], condition: .group, setting: .group)]
        let one = try dial("order", person: traits, oneOnOne: true)
        XCTAssertEqual(try XCTUnwrap(one.person), 0.12, accuracy: 1e-9)
        XCTAssertEqual(one.traitID, "p1|order|answer_first|one_on_one")
        XCTAssertEqual(one.help, "In your 1:1s")
        let group = try dial("order", person: traits, oneOnOne: false)
        XCTAssertEqual(try XCTUnwrap(group.person), 0.88, accuracy: 1e-9)
        XCTAssertEqual(group.traitID, "p1|order|path_first|group")
        XCTAssertEqual(group.help, "In group meetings")
        let plain = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9])], oneOnOne: true)
        XCTAssertNil(plain.help)
    }

    func testTheOwnersRingFollowsTheSameRule() throws {
        let owner = [Self.trait("order", "path_first", days: [1, 5, 9], person: "owner")]
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9])], owner: owner)
        XCTAssertEqual(try XCTUnwrap(d.owner), 0.88, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
        XCTAssertEqual(d.traitID, "p1|order|answer_first|any", "the click opens the person's trait, never the owner's")
        let unknown = try dial("order", person: [], owner: [Self.trait("order", "path_first", days: [1, 5, 9], person: "owner", state: .candidate)])
        XCTAssertNil(unknown.owner)
        XCTAssertNil(unknown.leans, "the lean is the person's dot's, never the ring's")
    }

    // MARK: The moments of both sides

    func testTheClickOpensAKnownTraitWhenTheDotLeansToASideThatDoesNotShow() throws {
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9]),
                                           trait("order", "path_first", days: [2, 3, 4, 6, 7], state: .hidden)])
        XCTAssertEqual(d.leans, .right)
        XCTAssertEqual(d.traitID, "p1|order|answer_first|any", "the click opens a trait that the Knowledge tab shows")
    }

    func testADotIsAButtonOnlyForATraitThatTheKnowledgeTabShows() throws {
        // Every dial of a person: the trait to open is one that shows, or there is none.
        let traits = [trait("order", "answer_first", days: [1, 5, 9]), trait("order", "path_first", days: [2, 3, 4, 6, 7], state: .hidden),
                      trait("risk", "downside_first", days: [1, 5, 9], state: .confirmed),
                      trait("pace", "long_turns", days: [1, 5, 9], state: .hidden, confidence: 0.9)]
        let shown = Set(traits.filter(\.isShown).map(\.id))
        let dials = PersonaDials.make(person: traits, owner: [], oneOnOne: false)
        XCTAssertEqual(dials.filter { $0.person != nil }.map(\.id), ["order", "risk", "pace"])
        for d in dials { XCTAssertTrue(d.traitID.map(shown.contains) ?? true, d.id) }
        XCTAssertNil(dials.first { $0.id == "pace" }?.traitID)
        XCTAssertNotNil(dials.first { $0.id == "pace" }?.person, "the dot stays")
    }

    func testATraitPassedAloneBringsItsCounterEvidence() throws {
        let against = Self.moments("order", "path_first", days: [9])
        let alone = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9], counter: against)])
        // 3 days against 1, all near in time: about a quarter of the way.
        XCTAssertEqual(try XCTUnwrap(alone.person), 0.12 + 0.76 * 0.25, accuracy: 0.01)
        XCTAssertEqual(alone.leans, .left)
        // The same moments as the other trait's support are counted once.
        let both = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9], counter: against),
                                              trait("order", "path_first", days: [9], state: .hidden)])
        XCTAssertEqual(try XCTUnwrap(both.person), try XCTUnwrap(alone.person), accuracy: 1e-9)
    }

    func testCounterEvidenceOfAValueThatIsOnNoSideAddsNothing() throws {
        // "Needs a second person" contradicts "in the room", and is not the dial's right side.
        let d = try dial("decision", person: [trait("decision", "in_the_room", days: [1, 5, 9],
                                                    counter: Self.moments("decision", "needs_second_person", days: [2, 3]))])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
    }

    func testTheOwnersNeverTakesAValueOffTheTrackAlsoAsCounterEvidence() throws {
        let against = Self.moments("order", "path_first", days: [2, 3, 4, 6])
        let d = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9], counter: against),
                                           trait("order", "path_first", days: [2, 3, 4, 6], state: .rejected)])
        XCTAssertEqual(try XCTUnwrap(d.person), 0.12, accuracy: 1e-9)
        let only = try dial("order", person: [trait("order", "path_first", days: [2, 3, 4, 6], state: .rejected)])
        XCTAssertNil(only.person)
    }

    // MARK: Settings

    func testAOneOnOnePersonReadsThe1To1MomentsWhenOnlyTheGroupHabitHasACondition() throws {
        // Says no later in groups only; plainly and by question in 1:1s, so "direct" has no condition of its own.
        let traits = [trait("objection", "silent_then_later", days: [2, 3, 4], condition: .group, setting: .group),
                      trait("objection", "direct", days: [1, 5, 9], setting: .oneOnOne,
                            counter: Self.moments("objection", "silent_then_later", days: [2, 3, 4]) + Self.moments("objection", "by_question", days: [6], setting: .oneOnOne)),
                      trait("objection", "by_question", days: [6], state: .hidden, setting: .oneOnOne)]
        let one = try dial("objection", person: traits, oneOnOne: true)
        XCTAssertEqual(try XCTUnwrap(one.person), 0.12 + 0.76 * 0.25, accuracy: 0.01)
        XCTAssertEqual(one.traitID, "p1|objection|direct|any")
        XCTAssertEqual(one.help, "In your 1:1s")
        let group = try dial("objection", person: traits, oneOnOne: false)
        XCTAssertEqual(try XCTUnwrap(group.person), 0.88, accuracy: 1e-9)
        XCTAssertEqual(group.traitID, "p1|objection|silent_then_later|group")
        XCTAssertEqual(group.help, "In group meetings")
    }

    func testTheOtherSettingWhenThePersonsOwnHasNoKnownTrait() throws {
        let traits = [trait("order", "answer_first", days: [1], state: .hidden, condition: .oneOnOne, setting: .oneOnOne),
                      trait("order", "path_first", days: [2, 3, 4, 6], condition: .group, setting: .group)]
        let one = try dial("order", person: traits, oneOnOne: true)
        XCTAssertEqual(try XCTUnwrap(one.person), 0.88, accuracy: 1e-9)
        XCTAssertEqual(one.help, "In group meetings", "the dot says where it was seen")
        let flipped = [trait("order", "answer_first", days: [1, 5, 9], condition: .oneOnOne, setting: .oneOnOne),
                       trait("order", "path_first", days: [2], state: .hidden, condition: .group, setting: .group)]
        let group = try dial("order", person: flipped, oneOnOne: false)
        XCTAssertEqual(try XCTUnwrap(group.person), 0.12, accuracy: 1e-9)
        XCTAssertEqual(group.help, "In your 1:1s")
    }

    func testTheHelpSaysWhenOnlyTheOwnersRingReadsOneSetting() throws {
        let ownerSplit = [Self.trait("order", "answer_first", days: [1, 5, 9], person: "owner", condition: .oneOnOne, setting: .oneOnOne),
                          Self.trait("order", "path_first", days: [2, 3, 4], person: "owner", condition: .group, setting: .group)]
        let plain = try dial("order", person: [trait("order", "answer_first", days: [1, 5, 9])], owner: ownerSplit, oneOnOne: true)
        XCTAssertEqual(try XCTUnwrap(plain.owner), 0.12, accuracy: 1e-9)
        XCTAssertEqual(plain.help, "You: in your 1:1s")
        let none = try dial("order", person: [], owner: ownerSplit, oneOnOne: false)
        XCTAssertEqual(none.help, "You: in group meetings")
        let split = [trait("order", "answer_first", days: [1, 5, 9], condition: .oneOnOne, setting: .oneOnOne),
                     trait("order", "path_first", days: [2, 3, 4], condition: .group, setting: .group)]
        XCTAssertEqual(try dial("order", person: split, owner: ownerSplit, oneOnOne: true).help, "In your 1:1s", "one setting for both is said once")
        let ownerGroup = [Self.trait("order", "path_first", days: [2, 3, 4], person: "owner", condition: .group, setting: .group),
                          Self.trait("order", "answer_first", days: [1], person: "owner", state: .hidden, condition: .oneOnOne, setting: .oneOnOne)]
        XCTAssertEqual(try dial("order", person: split, owner: ownerGroup, oneOnOne: true).help, "In your 1:1s · You: in group meetings")
    }

    // MARK: From the traits as code makes them

    func testFromEvidenceThroughTheTraits() throws {
        var persona = Persona(person: "p1", updated: PersonaTraitsTests.t0)
        persona.evidence = (1...7).map { PersonaTraitsTests.moment($0 * 4, "order", "answer_first") }
            + [PersonaTraitsTests.moment(30, "order", "path_first")]
            + (1...7).map { PersonaTraitsTests.moment($0 * 4, "pace", "long_turns") }
        let id = "p1|order|answer_first|any"
        persona.texts[id] = PersonaText(statement: "Sam asks for the answer before the reasons.", soDoThis: "Open with the answer in two sentences.",
                                        rating: .high, written: PersonaTraitsTests.t0, calls: 7, counter: 1)
        let traits = PersonaTraits.build(persona, answers: [])
        XCTAssertEqual(traits.first { $0.id == id }?.isShown, true)
        let dials = PersonaDials.make(person: traits, owner: [], oneOnOne: false)
        let order = try XCTUnwrap(dials.first { $0.id == "order" })
        // 7 days for and 1 against, none a year older than the newest.
        XCTAssertEqual(try XCTUnwrap(order.person), 0.12 + 0.76 / 8, accuracy: 0.01)
        XCTAssertEqual(order.leans, .left)
        XCTAssertEqual(order.traitID, id)
        // Code measures pace: its trait never shows by itself, and stands on the dial by its days and its number.
        let pace = try XCTUnwrap(dials.first { $0.id == "pace" })
        XCTAssertEqual(traits.first { $0.dimension == "pace" }?.isShown, false)
        XCTAssertEqual(try XCTUnwrap(pace.person), 0.88, accuracy: 1e-9)
        XCTAssertEqual(dials.filter { $0.person != nil }.count, 2)
    }
}
