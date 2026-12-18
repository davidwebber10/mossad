import XCTest
@testable import MossadCore

/// The Style dials: six fixed pairs of opposite values, a dot for the person and a ring for the owner.
final class PersonaDialsTests: XCTestCase {
    static func trait(_ dimension: String, _ value: String, days: [Int], person: String = "p1", state: PersonaTrait.State = .shown,
                      condition: PersonaSetting? = nil, setting: PersonaSetting = .group, strength: PersonaEvidence.Strength = .clear,
                      confidence: Double = 0.8) -> PersonaTrait {
        let support = days.map { PersonaTraitsTests.moment($0, dimension, value, call: "\(value)-\($0)-\(setting.rawValue)", strength: strength, setting: setting) }
        return PersonaTrait(id: PersonaTrait.id(person: person, dimension: dimension, value: value, condition: condition), person: person, dimension: dimension,
                            value: value, condition: condition, support: support, counter: [], supportDays: Double(days.count), counterDays: 0, text: nil,
                            answer: nil, confidence: confidence, state: state)
    }

    private func trait(_ dimension: String, _ value: String, days: [Int], state: PersonaTrait.State = .shown, condition: PersonaSetting? = nil,
                       setting: PersonaSetting = .group, strength: PersonaEvidence.Strength = .clear, confidence: Double = 0.8) -> PersonaTrait {
        Self.trait(dimension, value, days: days, state: state, condition: condition, setting: setting, strength: strength, confidence: confidence)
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
        XCTAssertEqual(d.traitID, "p1|pace|short_turns|any")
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
    }
}
