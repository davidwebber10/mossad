import XCTest
@testable import MossadCore

/// "You and <first name>": the sentences from the habits of both, from fixed words.
final class PersonaPairsTests: XCTestCase {
    private func person(_ dimension: String, _ value: String, confidence: Double = 0.8, state: PersonaTrait.State = .shown,
                        condition: PersonaSetting? = nil) -> PersonaTrait {
        PersonaDialsTests.trait(dimension, value, days: [1, 5, 9], person: "p1", state: state, condition: condition, confidence: confidence)
    }

    private func owner(_ dimension: String, _ value: String, confidence: Double = 0.8, state: PersonaTrait.State = .shown,
                       condition: PersonaSetting? = nil) -> PersonaTrait {
        PersonaDialsTests.trait(dimension, value, days: [1, 5, 9], person: "owner", state: state, condition: condition, confidence: confidence)
    }

    func testADifferenceSaysBothHalvesAndWhatToDo() throws {
        let rows = PersonaPairs.rows(person: [person("order", "answer_first")], owner: [owner("order", "path_first")], first: "Sam")
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(row.kind, .differs)
        XCTAssertEqual(row.dimension, .order)
        XCTAssertEqual(row.text, "You open with the path. Sam asks for the answer first.")
        XCTAssertFalse(row.tip.contains("{name}"))
        XCTAssertFalse(row.tip.isEmpty)
    }

    func testAMatchSaysBoth() throws {
        let row = try XCTUnwrap(PersonaPairs.rows(person: [person("objection", "direct")], owner: [owner("objection", "direct")], first: "Sam").first)
        XCTAssertEqual(row.kind, .matches)
        XCTAssertEqual(row.text, "You both say no plainly.")
    }

    func testValuesThatAreNotOppositesGiveNoRow() {
        let rows = PersonaPairs.rows(person: [person("order", "options_first")], owner: [owner("order", "answer_first")], first: "Sam")
        XCTAssertTrue(rows.isEmpty)
    }

    func testOnlyShownTraitsOfBoth() {
        XCTAssertTrue(PersonaPairs.rows(person: [person("order", "answer_first", state: .candidate)], owner: [owner("order", "path_first")], first: "Sam").isEmpty)
        XCTAssertTrue(PersonaPairs.rows(person: [person("order", "answer_first")], owner: [owner("order", "path_first", state: .hidden)], first: "Sam").isEmpty)
        XCTAssertEqual(PersonaPairs.rows(person: [person("order", "answer_first", state: .confirmed)], owner: [owner("order", "path_first")], first: "Sam").count, 1)
    }

    func testOnlyTheSixDimensions() {
        let rows = PersonaPairs.rows(person: [person("evidence", "numbers"), person("authority", "decides_alone")],
                                     owner: [owner("evidence", "numbers"), owner("authority", "refers_up")], first: "Sam")
        XCTAssertTrue(rows.isEmpty)
    }

    func testDifferencesFirstThenByTheSmallerConfidenceAtMostThree() {
        let rows = PersonaPairs.rows(
            person: [person("order", "answer_first", confidence: 0.95), person("detail", "big_picture", confidence: 0.75),
                     person("risk", "downside_first", confidence: 0.9), person("objection", "direct", confidence: 0.99),
                     person("decision", "in_the_room", confidence: 0.9)],
            owner: [owner("order", "path_first", confidence: 0.72), owner("detail", "detail_first", confidence: 0.9),
                    owner("risk", "upside_first", confidence: 0.85), owner("objection", "direct", confidence: 0.99),
                    owner("decision", "asks_for_time", confidence: 0.71)],
            first: "Sam")
        XCTAssertEqual(rows.map(\.dimension), [.risk, .detail, .order])
        XCTAssertTrue(rows.allSatisfy { $0.kind == .differs }, "the match waits behind every difference")
    }

    func testAMatchShowsWhenFewerThanThreeDiffer() {
        let rows = PersonaPairs.rows(person: [person("order", "answer_first"), person("objection", "direct", confidence: 0.99)],
                                     owner: [owner("order", "path_first"), owner("objection", "direct", confidence: 0.99)], first: "Sam")
        XCTAssertEqual(rows.map(\.kind), [.differs, .matches])
    }

    func testOneRowForEachDimension() {
        let rows = PersonaPairs.rows(person: [person("objection", "silent_then_later", confidence: 0.8), person("objection", "by_question", confidence: 0.9)],
                                     owner: [owner("objection", "direct", confidence: 0.95)], first: "Sam")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.text, "You say no plainly. Sam asks questions instead of saying no.")
    }

    func testSettingsMustAgree() {
        let rows = PersonaPairs.rows(person: [person("order", "answer_first", condition: .oneOnOne)], owner: [owner("order", "path_first", condition: .group)],
                                     first: "Sam")
        XCTAssertTrue(rows.isEmpty, "a habit in 1:1s and one in groups do not meet")
        XCTAssertEqual(PersonaPairs.rows(person: [person("order", "answer_first", condition: .oneOnOne)], owner: [owner("order", "path_first")], first: "Sam").count, 1)
    }

    func testThePaceRowUsesTheMeasuredRule() {
        let rows = PersonaPairs.rows(person: [person("pace", "long_turns", confidence: 0.8, state: .hidden)],
                                     owner: [owner("pace", "short_turns", confidence: 0.8, state: .hidden)], first: "Sam")
        XCTAssertEqual(rows.first?.text, "You speak in short turns. Sam speaks in long turns.")
    }

    // MARK: The words

    func testEveryValueAndEveryPairHasItsWords() {
        let name = "Sam"
        func check(_ text: String?, limit: Int, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let text else { return XCTFail("missing: \(what)", file: file, line: line) }
            let filled = text.replacingOccurrences(of: "{name}", with: name)
            XCTAssertFalse(filled.trimmingCharacters(in: .whitespaces).isEmpty, "empty: \(what)", file: file, line: line)
            XCTAssertLessThanOrEqual(filled.split(whereSeparator: \.isWhitespace).count, limit, "too long: \(what): \(filled)", file: file, line: line)
            XCTAssertFalse(filled.contains("\u{2014}"), "em dash: \(what)", file: file, line: line)
            XCTAssertFalse(filled.contains("{") || filled.contains("}"), "a mark left: \(what)", file: file, line: line)
            XCTAssertNil(PersonaWords.bannedWord(in: filled), "a word the persona check refuses: \(what)", file: file, line: line)
        }
        for d in PersonaPairs.dimensions {
            for value in d.values {
                let w = PersonaPairs.words[d]?[value]
                check(w?.owner, limit: 9, "\(d) \(value) owner")
                XCTAssertTrue(w?.owner.hasPrefix("You ") ?? false, "\(d) \(value) owner speaks to the owner")
                check(w?.person, limit: 9, "\(d) \(value) person")
                XCTAssertTrue(w?.person.hasPrefix("{name} ") ?? false, "\(d) \(value) person names the person")
                check(w?.both, limit: 10, "\(d) \(value) both")
                XCTAssertTrue(w?.both.hasPrefix("You both ") ?? false, "\(d) \(value) both")
                check(w?.matchTip, limit: 14, "\(d) \(value) match tip")
                for other in d.values where other != value {
                    check(PersonaPairs.tips[d]?[value]?[other], limit: 14, "\(d) tip from \(value) to \(other)")
                }
            }
        }
    }

    func testEveryTextEndsAsASentence() {
        for d in PersonaPairs.dimensions {
            for (_, w) in PersonaPairs.words[d] ?? [:] {
                for t in [w.owner, w.person, w.both] { XCTAssertFalse(t.hasSuffix("."), "the row adds the stop: \(t)") }
                XCTAssertTrue(w.matchTip.hasSuffix("."))
            }
            for (_, byOther) in PersonaPairs.tips[d] ?? [:] {
                for (_, tip) in byOther { XCTAssertTrue(tip.hasSuffix("."), tip) }
            }
        }
    }
}
