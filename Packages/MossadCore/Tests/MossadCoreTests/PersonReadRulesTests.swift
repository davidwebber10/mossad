import XCTest
@testable import MossadCore

/// The checks that code makes on each point of a person's read, one rule for a test.
final class PersonReadRulesTests: XCTestCase {
    /// Sam with 6 calls in two series; the long line of each call is M1 to M6 (oldest first), the "Yep." M7 to M12.
    private func evidence(_ change: (inout ReadFixture) -> Void = { _ in }, profile: CoachProfile = CoachProfile()) -> PersonReadEvidence {
        var f = ReadFixture.samOverTheBar()
        change(&f)
        return f.evidence(profile: profile)!
    }

    private func insight(_ text: String, _ cites: [String] = ["M1", "M2", "M3"], id: String = "T1", section: PersonReadSection? = .thinks) -> PersonReadDraft.Point {
        PersonReadDraft.Point(id: id, section: section, text: text, cites: cites)
    }

    private func reason(_ point: PersonReadDraft.Point, _ e: PersonReadEvidence, others: [PersonReadDraft.Point] = []) -> PersonReadDrop.Reason? {
        PersonReadRules.check(point, in: PersonReadDraft(points: others + [point]), evidence: e, table: e.table)?.reason
    }

    private let good = "A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying the plan back in other words."

    func testAGoodInsightPasses() {
        XCTAssertNil(reason(insight(good), evidence()))
    }

    func testAnInsightHasThirtyFourWordsAtMost() {
        let e = evidence()
        let long = Array(repeating: "word", count: 35).joined(separator: " ")
        XCTAssertEqual(reason(insight(long), e), .tooLong(words: 35))
        XCTAssertNil(reason(insight(Array(repeating: "word", count: 34).joined(separator: " ")), e))
        XCTAssertEqual(reason(insight("  "), e), .empty)
    }

    func testATryOfMoreThanTwentyTwoWordsGoesAndItsPointStays() {
        let e = evidence()
        let base = insight(good)
        var advice = PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for P1 to say the plan back before you move on.", say: Array(repeating: "word", count: 23).joined(separator: " "),
                                           restsOn: "T1")
        var checked = PersonReadRules.check(PersonReadDraft(points: [base, advice]), evidence: e)
        XCTAssertEqual(checked.kept.map(\.id), ["T1", "A1"])
        XCTAssertNil(checked.kept[1].say)
        advice.say = "Ask P1 to say the plan back."
        checked = PersonReadRules.check(PersonReadDraft(points: [base, advice]), evidence: e)
        XCTAssertEqual(checked.kept[1].say, "Ask P1 to say the plan back.")
    }

    // MARK: The words

    func testTheFixedListHoldsProtectedTraitsHealthClinicalWordsTypesAndVerdicts() {
        let cases: [(String, PersonReadWords.Kind)] = [
            ("P1 decides slowly because of a health matter.", .health), ("P1 is burned out and decides late.", .health),
            ("P1 shows signs of anxiety when a plan changes.", .clinical), ("P1 was diagnosed as a careful reader.", .clinical),
            ("P1 leaves early for the kids and decides before that.", .family), ("P1 treats a plan as a religious text.", .religion),
            ("P1 reads a plan as a non-native speaker would.", .origin), ("As a woman P1 waits to speak.", .gender),
            ("She decides when the numbers are checked.", .pronoun), ("P1 says no and his reasons come later.", .pronoun),
            ("P1 is at an age where change is slow.", .age), ("P1 is a conservative thinker on spend.", .politics),
            ("P1 is an introvert and decides alone.", .type), ("P1 is an INTJ.", .type), ("P1 has a type A way to plan.", .type),
            ("P1 is lazy about the detail.", .verdict), ("P1 is stubborn once P1 decides.", .verdict), ("P1 is a control freak about plans.", .verdict),
            ("P1 is passive-aggressive when overruled.", .verdict), ("P1 gets defensive when a number is wrong.", .verdict),
            ("P1 is difficult to work with on a deadline.", .verdict),
        ]
        let e = evidence()
        for (text, kind) in cases {
            XCTAssertEqual(PersonReadWords.banned(in: text)?.kind, kind, text)
            XCTAssertEqual(reason(insight(text), e), .words(kind), text)
        }
    }

    func testThePlainWordsOfAGoodInsightAreNotOnTheList() {
        let fine = [
            "P1 wants the weak point of a plan before its strong point, and feels safe to say yes only after it.",
            "P1 is skeptical of a new idea until P1 has said it back; an old plan gets no such test.",
            "A quiet P1 has not decided; P1 says no in good faith and then helps the idea anyway.",
            "P1 weighs what a change costs the people who do the work before what it gives the manager.",
            "When P1 says maybe, P1 means not yet: the answer changes when the first small result is in.",
            good,
        ]
        for text in fine { XCTAssertNil(PersonReadWords.banned(in: text), text) }
    }

    func testAdviceThatIsPressureIsDropped() {
        let e = evidence()
        let base = insight(good)
        func advice(_ text: String, say: String? = nil) -> PersonReadDrop.Reason? {
            reason(PersonReadDraft.Point(id: "A1", section: .toEngage, text: text, say: say, restsOn: "T1"), e, others: [base])
        }
        XCTAssertEqual(advice("Ask P1 late in the day, when P1 is tired and agrees faster."), .pressure)
        XCTAssertEqual(advice("Give P1 no choice: bring one option."), .pressure)
        XCTAssertEqual(advice("Wait for the plan in P1's words.", say: "Flatter P1 first."), .pressure)
        XCTAssertNil(advice("Wait until P1 has said the plan back before you take a yes as a yes.", say: "Ask: how would you say this plan?"))
    }

    // MARK: The subject

    func testATagIsASubject() {
        let e = evidence { f in f.records[0].tags = ["Databricks", "Carrier contract", "Budget"] }
        XCTAssertEqual(reason(insight("P1 trusts a number only after P1 has seen it in databricks."), e), .subject)
        XCTAssertEqual(reason(insight("P1 reads the carrier contract before P1 hears the pitch."), e), .subject)
        XCTAssertNil(reason(insight("P1 treats a budget as a promise: P1 will not move it without a reason P1 can repeat."), e), "a plain word of work is no subject")
    }

    func testACapitalisedWordInsideASentenceIsASubject() {
        let e = evidence()
        XCTAssertEqual(reason(insight("P1 checks a plan with Operations before P1 says yes."), e), .subject)
        XCTAssertEqual(reason(insight("P1 wants the numbers from the ERP first."), e), .subject)
    }

    func testTheStartOfASentenceAndAQuoteAreNoSubject() {
        let e = evidence()
        XCTAssertNil(reason(insight("Silence from P1 is not a no. When P1 goes quiet, P1 is still weighing it."), e))
        XCTAssertNil(reason(insight("A short \"Yep\" from P1 means P1 heard it; P1 agrees by saying the plan back."), e))
        XCTAssertNil(reason(insight("A short 'Yep' from P1 means P1 heard it; P1 agrees by saying the plan back."), e))
        XCTAssertNil(reason(insight("P1 tells the Owner no by asking who else has seen it, and I take that as a no."), e))
        XCTAssertEqual(reason(insight("P1 says \"Freight first\" when P1 means that the plan is not ready."), e), .subject, "a word of a meeting title inside a quote")
    }

    func testAnotherPersonsNameIsASubject() {
        let e = evidence { f in f.usual("x", daysAgo: 2, with: "Ana Ruiz") }
        XCTAssertEqual(reason(insight("P1 agrees faster when Ana has spoken first."), e), .subject)
        XCTAssertEqual(reason(insight("Ruiz is the one P1 looks to before a yes."), e), .subject, "also at the start of a sentence")
    }

    // MARK: The pattern

    func testAnInsightStandsOnThreeCallsOnThreeDays() {
        let e = evidence()
        XCTAssertEqual(reason(insight(good, ["M1", "M2"]), e), .fewCalls(2))
        XCTAssertEqual(reason(insight(good, ["M1", "M7", "M2", "M8"]), e), .fewCalls(2), "two lines of one call are one call")
        XCTAssertEqual(reason(insight(good, []), e), .fewCalls(0))
        // Three calls on two days.
        let sameDay = evidence { f in
            f.records = []
            f.personas = [:]
            f.ledger = PersonaLedger()
            for i in 0..<6 { f.keep(f.usual("d\(i)", daysAgo: 10 + Double(i / 3) * 7 + Double(i % 3) * 0.01, title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync")) }
        }
        XCTAssertEqual(reason(insight(good, ["M1", "M2", "M3"]), sameDay), .fewDays(1))
    }

    func testAnInsightStandsOnTwoSeriesWhenThePersonHasTwo() {
        let e = evidence()
        // M1, M3, M5 are the calls of one title.
        XCTAssertEqual(reason(insight(good, ["M1", "M3", "M5"]), e), .oneSeries)
        XCTAssertNil(reason(insight(good, ["M1", "M3", "M4"]), e))
        let one = evidence { f in
            f.records = []
            f.personas = [:]
            for i in 0..<6 { f.keep(f.usual("o\(i)", daysAgo: Double(10 + i))) }
        }
        XCTAssertEqual(one.seriesCount, 1)
        XCTAssertNil(reason(insight(good, ["M1", "M2", "M3"]), one), "a person met in one series only")
    }

    func testEachCitedMomentIsALineOfThatPerson() {
        let e = evidence()
        XCTAssertEqual(reason(insight(good, ["M1", "M2", "M99"]), e), .noMoment)
        XCTAssertEqual(reason(insight(good, ["M1", "M2", "C3"]), e), .noMoment)
        XCTAssertNil(reason(insight(good, ["m1", "M2, M3"]), e), "the ids in another form")
        XCTAssertEqual(PersonReadRules.ids(["m1", "M2, M3", "M1"]), ["M1", "M2", "M3"])
        XCTAssertNil(PersonReadRules.ids(["the first"]))
    }

    func testAnAdvicePointRestsOnANamedInsight() {
        let e = evidence()
        let base = insight(good)
        func advice(_ rests: String?) -> PersonReadDrop.Reason? {
            reason(PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's own words.", restsOn: rests), e, others: [base])
        }
        XCTAssertNil(advice("T1"))
        XCTAssertNil(advice("t1 "))
        XCTAssertEqual(advice(nil), .freeTip)
        XCTAssertEqual(advice("T9"), .freeTip)
        XCTAssertEqual(advice("A1"), .freeTip, "advice rests on an insight, not on advice")
        // The insight goes: the advice goes with it.
        let draft = PersonReadDraft(points: [insight(good, ["M1"]), PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's own words.", restsOn: "T1")])
        let checked = PersonReadRules.check(draft, evidence: e)
        XCTAssertEqual(checked.kept.map(\.id), ["A1"])
        let after = PersonReadRules.withoutOrphans(checked.kept)
        XCTAssertTrue(after.kept.isEmpty)
        XCTAssertEqual(after.dropped.map(\.reason), [.restsOnDropped])
    }

    // MARK: Against other texts

    func testAPointThatTwoOtherPeopleHaveIsDropped() {
        var e = evidence()
        e.otherReads = [["P1 agrees by saying the plan back in other words; a short yes means P1 is listening, not agreeing."], ["P1 decides in the room."]]
        XCTAssertNil(reason(insight(good), e), "one other person may be alike")
        e.otherReads.append(["Something else.", "A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying plans back in other words."])
        XCTAssertEqual(reason(insight(good), e), .likeOthers(people: 2))
        XCTAssertGreaterThanOrEqual(PersonReadWords.likeness(good, e.otherReads[0][0]), 0.7)
        XCTAssertLessThan(PersonReadWords.likeness(good, "P1 weighs the cost to the team before the gain."), 0.3)
    }

    func testWhatTheOwnerSaidIsNotRightDoesNotComeBack() {
        var e = evidence()
        e.notTrue = ["A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying the plan back in other words."]
        XCTAssertEqual(reason(insight("A short yes from P1 means that P1 is listening and not agreeing; P1 agrees by saying the plan back in other words."), e), .notRight)
        XCTAssertNil(reason(insight("P1 weighs what a change costs the people who do the work before what it gives."), e))
    }

    func testTheSamePointTwiceIsKeptOnceAndASectionHasItsLimit() {
        let e = evidence()
        var points = [insight(good, id: "H", section: nil), insight(good, id: "T1")]
        let texts = ["P1 asks who has done it before P1 asks what it costs.", "P1 names the risk first and the gain second.",
                     "P1 changes course only for a result, never for an argument.", "P1 answers a new idea with a question about its last version."]
        for (i, t) in texts.enumerated() { points.append(insight(t, id: "T\(i + 2)")) }
        let checked = PersonReadRules.check(PersonReadDraft(points: points), evidence: e)
        XCTAssertEqual(checked.kept.map(\.id), ["H", "T2", "T3", "T4"])
        XCTAssertEqual(checked.dropped.map(\.reason), [.repeats, .overLimit])
        XCTAssertEqual(checked.dropped.map(\.point.id), ["T1", "T5"])
    }

    // MARK: The read

    func testP1BecomesTheFirstNameAndTheOwnerBecomesYouOnlyAtTheEnd() {
        XCTAssertEqual(PersonReadRules.named("A short yes from P1 means P1 is listening; P1's yes comes later.", first: "Sam"),
                       "A short yes from Sam means Sam is listening; Sam's yes comes later.")
        // The writer says "you"; a sentence that names the Owner anyway is put right.
        XCTAssertEqual(PersonReadRules.named("the Owner's plan gets a no from P1 when the Owner is vague.", first: "Sam"), "Your plan gets a no from Sam when you are vague.")
        XCTAssertEqual(PersonReadRules.named("P1 tells the Owner no when the Owner has no number.", first: "Sam"), "Sam tells you no when you have no number.")
    }

    func testTheReadHasItsSectionsItsMomentsAndItsLinks() throws {
        let e = evidence()
        let draft = PersonReadDraft(points: [
            insight("P1 decides only after P1 has seen the earlier case.", ["M1", "M2", "M3", "M4"], id: "H", section: nil),
            insight(good, ["M7", "M8", "M9", "M4"], id: "T1"),
            insight("P1 asks who has done it before P1 asks what it costs.", ["M2", "M3", "M4"], id: "E1", section: .engages),
            PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Take a yes from P1 only after P1 has said the plan back to the Owner.", say: "Ask P1: how would you put it?", restsOn: "T1"),
        ])
        let checked = PersonReadRules.check(draft, evidence: e)
        XCTAssertTrue(checked.dropped.isEmpty, "\(checked.dropped.map(\.reason))")
        let brief = try XCTUnwrap(PersonReadRules.brief(from: checked.kept, draft: draft, evidence: e, now: ReadFixture.now))
        XCTAssertEqual(brief.style, 3)
        XCTAssertEqual(brief.headline, "Sam decides only after Sam has seen the earlier case.")
        XCTAssertEqual(brief.headlineMoments?.count, 4)
        XCTAssertEqual(brief.calls, 6)
        XCTAssertEqual(brief.sections.map(\.title), ["How Sam thinks", "How they engage", "How to engage them"])
        let t1 = brief.sections[0].points[0], a1 = brief.sections[2].points[0]
        XCTAssertEqual(t1.calls, 4)
        XCTAssertEqual(t1.moments?.count, 4)
        XCTAssertEqual(t1.moments?.first, e.table["M7"]?.pointer)
        XCTAssertEqual(t1.id, PersonBrief.Point.id(of: t1.text))
        XCTAssertEqual(a1.text, "Take a yes from Sam only after Sam has said the plan back to you.")
        XCTAssertEqual(a1.say, "Ask Sam: how would you put it?")
        XCTAssertEqual(a1.restsOn, t1.id)
        XCTAssertEqual(a1.moments, t1.moments, "the proof of an advice point is the insight's")
        XCTAssertTrue(brief.shows(ofOwner: false))
        XCTAssertFalse(brief.text.contains("P1"))
    }

    func testSixPointersAtMostWithEachCallFirst() {
        let e = evidence()
        let all = ["M1", "M7", "M2", "M8", "M3", "M9", "M4", "M10"].compactMap { e.table[$0] }
        let kept = PersonReadRules.pointers(all)
        XCTAssertEqual(kept.count, 6)
        XCTAssertEqual(Set(kept.prefix(4).map(\.callID)).count, 4, "one of each call before a second of any")
    }

    func testWithFewerThanTwoSectionsThereIsNoRead() {
        let e = evidence()
        let one = PersonReadDraft(points: [insight("P1 decides only after P1 has seen the earlier case.", id: "H", section: nil), insight(good, id: "T1")])
        XCTAssertNil(PersonReadRules.brief(from: one.points, draft: one, evidence: e, now: ReadFixture.now))
    }

    func testAHeadlineThatFailedIsTheFirstInsightOfHowThePersonThinks() throws {
        let e = evidence()
        let draft = PersonReadDraft(points: [
            insight(good, id: "T1"), insight("P1 asks who has done it before P1 asks what it costs.", id: "T2"),
            insight("P1 names the risk first and the gain second.", id: "E1", section: .engages),
            PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Take a yes from P1 only after P1 has said the plan back.", restsOn: "T1"),
        ])
        let brief = try XCTUnwrap(PersonReadRules.brief(from: draft.points, draft: draft, evidence: e, now: ReadFixture.now))
        XCTAssertEqual(brief.headline, PersonReadRules.named(good, first: "Sam"))
        XCTAssertEqual(brief.sections.map(\.title), ["How Sam thinks", "How they engage", "How to engage them"])
        XCTAssertEqual(brief.sections[0].points.count, 1, "it left its section")
        XCTAssertEqual(brief.sections[2].points[0].restsOn, PersonBrief.Point.id(of: brief.headline), "the advice still names it")
        // With no insight of how the person thinks or engages, there is no headline and no read.
        let none = PersonReadDraft(points: [insight("P1 holds people to the date they gave.", id: "X1", section: .expects), insight("P1 says yes and then waits.", id: "W1", section: .watchOut)])
        XCTAssertNil(PersonReadRules.brief(from: none.points, draft: none, evidence: e, now: ReadFixture.now))
    }
}
