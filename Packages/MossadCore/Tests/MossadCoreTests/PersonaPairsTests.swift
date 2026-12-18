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
        XCTAssertEqual(rows.first?.text, "You say no plainly. Sam says no with a question.")
        XCTAssertEqual(rows.first?.tip, "A question from Sam may hold a concern. Answer each one fully.")
    }

    func testSettingsMustAgree() {
        let rows = PersonaPairs.rows(person: [person("order", "answer_first", condition: .oneOnOne)], owner: [owner("order", "path_first", condition: .group)],
                                     first: "Sam")
        XCTAssertTrue(rows.isEmpty, "a habit in 1:1s and one in groups do not meet")
    }

    func testAHabitOfOneSettingSaysItsSetting() {
        func text(_ p: PersonaTrait, _ o: PersonaTrait) -> String? { PersonaPairs.rows(person: [p], owner: [o], first: "Sam").first?.text }
        XCTAssertEqual(text(person("order", "answer_first", condition: .oneOnOne), owner("order", "path_first")),
                       "You open with the path. In your 1:1s, Sam asks for the answer first.")
        XCTAssertEqual(text(person("order", "answer_first"), owner("order", "path_first", condition: .group)),
                       "In group meetings, you open with the path. Sam asks for the answer first.")
        XCTAssertEqual(text(person("order", "answer_first", condition: .oneOnOne), owner("order", "path_first", condition: .oneOnOne)),
                       "In your 1:1s, you open with the path and Sam asks for the answer first.")
        XCTAssertEqual(text(person("objection", "direct", condition: .group), owner("objection", "direct")),
                       "In group meetings, you both say no plainly.")
        XCTAssertEqual(text(person("objection", "direct"), owner("objection", "direct", condition: .oneOnOne)),
                       "In your 1:1s, you both say no plainly.")
    }

    func testThePersonsOwnSettingComesFirstWhenTheCallerSaysIt() {
        // Sam asks for the answer in 1:1s and for the path in groups; the owner opens with the path everywhere.
        let sam = [person("order", "answer_first", confidence: 0.75, condition: .oneOnOne), person("order", "path_first", confidence: 0.9, condition: .group)]
        let me = [owner("order", "path_first")]
        XCTAssertEqual(PersonaPairs.rows(person: sam, owner: me, first: "Sam", oneOnOne: true).map(\.text),
                       ["You open with the path. In your 1:1s, Sam asks for the answer first."])
        XCTAssertEqual(PersonaPairs.rows(person: sam, owner: me, first: "Sam", oneOnOne: false).map(\.text),
                       ["In group meetings, you both put the path first."], "as the Style dial reads the group moments of a person with no 1:1s")
        XCTAssertEqual(PersonaPairs.rows(person: sam, owner: me, first: "Sam").first?.kind, .differs, "not said: a difference first")
        // The other setting when the own one has no pair.
        let onlyGroup = [person("order", "path_first", condition: .group)]
        XCTAssertEqual(PersonaPairs.rows(person: onlyGroup, owner: me, first: "Sam", oneOnOne: true).map(\.text), ["In group meetings, you both put the path first."])
    }

    func testNoRowsWithoutAFirstName() {
        XCTAssertTrue(PersonaPairs.rows(person: [person("order", "answer_first")], owner: [owner("order", "path_first")], first: "  ").isEmpty)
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
            XCTAssertFalse(filled.contains(where: \.isNumber), "a number: \(what)", file: file, line: line)
            XCTAssertNil(PersonaWords.bannedWord(in: filled), "a word the persona check refuses: \(what)", file: file, line: line)
        }
        XCTAssertEqual(Set(PersonaPairs.words.keys), Set(PersonaPairs.dimensions))
        XCTAssertEqual(Set(PersonaPairs.tips.keys), Set(PersonaPairs.dimensions))
        for d in PersonaPairs.dimensions {
            XCTAssertEqual(Set(PersonaPairs.words[d]?.keys.map { $0 } ?? []), Set(d.values), "\(d): a value that the dimension does not have")
            for value in d.values {
                let w = PersonaPairs.words[d]?[value]
                check(w?.owner, limit: PersonaPairs.halfWords, "\(d) \(value) owner")
                XCTAssertTrue(w?.owner.hasPrefix("You ") ?? false, "\(d) \(value) owner speaks to the owner")
                check(w?.person, limit: PersonaPairs.halfWords, "\(d) \(value) person")
                XCTAssertTrue(w?.person.hasPrefix("{name} ") ?? false, "\(d) \(value) person names the person")
                check(w?.both, limit: PersonaPairs.halfWords, "\(d) \(value) both")
                XCTAssertTrue(w?.both.hasPrefix("You both ") ?? false, "\(d) \(value) both")
                check(w?.matchTip, limit: PersonaPairs.tipWords, "\(d) \(value) match tip")
                XCTAssertEqual(Set(PersonaPairs.tips[d]?[value]?.keys.map { $0 } ?? []), Set(d.values).subtracting([value]), "\(d) tips from \(value)")
                for other in d.values where other != value {
                    check(PersonaPairs.tips[d]?[value]?[other], limit: PersonaPairs.tipWords, "\(d) tip from \(value) to \(other)")
                }
            }
        }
    }

    /// What the page says of the person is an act that a call shows, by the persona step's own word check.
    func testThePersonsHalfPassesThePersonaWordCheckWithEachTip() {
        for d in PersonaPairs.dimensions {
            for value in d.values {
                guard let w = PersonaPairs.words[d]?[value] else { return XCTFail("missing: \(d) \(value)") }
                let statement = w.person.replacingOccurrences(of: "{name}", with: "Sam") + "."
                let tips = [w.matchTip] + d.values.compactMap { PersonaPairs.tips[d]?[$0]?[value] }
                for tip in tips {
                    let problems = PersonaWords.problems(statement: statement, soDoThis: tip.replacingOccurrences(of: "{name}", with: "Sam"))
                    XCTAssertEqual(problems, [], "\(d) \(value): \(statement) \(tip)")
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

    /// Every pair of values of every dimension, as the page would say it: a match for the same value, a difference
    /// for opposites, and no row for two values that one person can have both.
    func testEveryPairOfValuesGivesARowOnlyForAMatchOrForOpposites() throws {
        let settings: [PersonaSetting?] = [nil, .oneOnOne, .group]
        for d in PersonaPairs.dimensions {
            for o in d.values {
                for p in d.values {
                    for (mine, theirs) in settings.flatMap({ a in settings.map { (a, $0) } }) where mine == nil || theirs == nil || mine == theirs {
                        let pair = PersonaPairs.pair(d, owner: o, person: p, first: "Sam", ownerIn: mine, personIn: theirs)
                        if o != p, !PersonaDimension.contradicts(d.rawValue, o, p) {
                            XCTAssertNil(pair, "\(d) \(o) and \(p) can both be a habit")
                            continue
                        }
                        let row = try XCTUnwrap(pair, "\(d) \(o) \(p)")
                        XCTAssertEqual(row.kind, o == p ? .matches : .differs)
                        XCTAssertEqual(row.dimension, d)
                        for text in [row.text, row.tip] {
                            XCTAssertTrue(text.hasSuffix("."), text)
                            XCTAssertFalse(text.contains("..") || text.contains("{") || text.contains("  ") || text.contains("\u{2014}"), text)
                            XCTAssertEqual(text.first?.isUppercase, true, text)
                        }
                        XCTAssertTrue(row.text.contains(o == p ? "ou both " : "Sam "), row.text)
                        XCTAssertEqual(row.text.contains("1:1s") || row.text.contains("group meetings"), mine != nil || theirs != nil, row.text)
                    }
                }
            }
        }
    }
}
