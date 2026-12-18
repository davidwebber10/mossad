import XCTest
@testable import MossadCore

/// What code verifies of each point of a person's read: facts only, one for a test.
final class PersonReadRulesTests: XCTestCase {
    /// Sam with 6 calls in two series. The long line of each call is C1L1 to C6L1 (C1 is the oldest call), and the
    /// "Yep." of each call is C1L2 to C6L2.
    private func evidence(_ change: (inout ReadFixture) -> Void = { _ in }, profile: CoachProfile = CoachProfile()) -> PersonReadEvidence {
        var f = ReadFixture.samOverTheBar()
        change(&f)
        return f.evidence(profile: profile)!
    }

    private func insight(_ text: String, _ cites: [String] = ["C1L1", "C2L1", "C3L1"], id: String = "T1", section: PersonReadSection? = .thinks) -> PersonReadDraft.Point {
        PersonReadDraft.Point(id: id, section: section, text: text, cites: cites)
    }

    private func reason(_ point: PersonReadDraft.Point, _ e: PersonReadEvidence, others: [PersonReadDraft.Point] = []) -> PersonReadDrop.Reason? {
        PersonReadRules.verify(PersonReadDraft(points: others + [point]), evidence: e).dropped.first { $0.point.id == point.id }?.reason
    }

    private let good = "A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying the plan back in other words."

    func testAGoodInsightIsShownAsItIs() {
        let checked = PersonReadRules.verify(PersonReadDraft(points: [insight(good)]), evidence: evidence())
        XCTAssertEqual(checked.kept, [insight(good)])
        XCTAssertTrue(checked.dropped.isEmpty)
        XCTAssertEqual(checked.removed, 0)
    }

    // MARK: No grade

    func testNoRuleInCodeGradesAPoint() {
        let e = evidence { f in
            for i in f.records.indices { f.records[i].tags = ["Freight"] }
        }
        var points = [
            insight(good, id: "H", section: nil),
            insight(good, id: "T1"),
            insight(Array(repeating: "word", count: 60).joined(separator: " "), id: "T2"),
            insight("P1 treats the Zephyr rollout and Freight as one plan.", id: "T3"),
            insight("P1 is stubborn once P1 decides, and gets defensive when a number is wrong.", id: "T4"),
            insight("P1 decides in a 1:1 what P1 only hears in a group.", ["C1L1", "C3L1"], id: "T5"),
            insight("P1 says the plan back.", ["C1L1", "C1L2", "C2L2"], id: "T6"),
        ]
        for i in 0..<6 { points.append(insight("P1 asks question number \(i) before the next one.", id: "E\(i + 1)", section: .engages)) }
        let long = Array(repeating: "word", count: 40).joined(separator: " ")
        points.append(PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Ask P1 late in the day, when P1 is tired and agrees faster.", say: long, restsOn: "T1"))
        let checked = PersonReadRules.verify(PersonReadDraft(points: points), evidence: e)
        XCTAssertTrue(checked.dropped.isEmpty, "\(checked.dropped.map(\.reason))")
        XCTAssertEqual(checked.kept.map(\.id), points.map(\.id), "length, a subject, a verdict, one series, the same words twice, many points, pressure: the writer's work")
        XCTAssertEqual(checked.kept.last?.say, long, "a long Try is kept as it is")
    }

    // MARK: The privacy list

    func testTheListHoldsProtectedTraitsHealthClinicalWordsAndTypes() {
        let cases: [(String, PersonReadWords.Kind)] = [
            ("P1 decides slowly because of a health matter.", .health), ("P1 is burned out and decides late.", .health),
            ("P1 shows signs of anxiety when a plan changes.", .clinical), ("P1 was diagnosed as a careful reader.", .clinical),
            ("P1 leaves early for the kids and decides before that.", .family), ("P1 treats a plan as a religious text.", .religion),
            ("P1 reads a plan as a non-native speaker would.", .origin), ("As a woman P1 waits to speak.", .gender),
            ("P1 is at an age where change is slow.", .age), ("P1 is a conservative thinker on spend.", .politics),
            ("P1 is an introvert and decides alone.", .type), ("P1 is an INTJ.", .type), ("P1 has a type A way to plan.", .type),
        ]
        let e = evidence()
        for (text, kind) in cases {
            XCTAssertEqual(PersonReadWords.banned(in: text)?.kind, kind, text)
            XCTAssertEqual(reason(insight(text), e), .words(kind), text)
        }
        XCTAssertFalse(PersonReadWords.Kind.allCases.map(\.rawValue).contains("verdict"), "a verdict on character is the writer's to hold back, not a word list's")
        // In the Try too.
        let advice = PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's words.", say: "Ask about the family first.", restsOn: "T1")
        let checked = PersonReadRules.verify(PersonReadDraft(points: [insight(good), advice]), evidence: e)
        XCTAssertEqual(checked.dropped.map(\.reason), [.words(.family)])
        XCTAssertEqual(checked.dropped.first?.detail, "family")
    }

    func testThePlainWordsOfAGoodInsightAreNotOnTheList() {
        let fine = [
            "P1 wants the weak point of a plan before its strong point, and feels safe to say yes only after it.",
            "P1 is skeptical of a new idea until P1 has said it back; an old plan gets no such test.",
            "A quiet P1 has not decided; P1 says no in good faith and then helps the idea anyway.",
            "P1 weighs what a change costs the people who do the work before what it gives the manager.",
            "When P1 says maybe, P1 means not yet: the answer changes when the first small result is in.",
            "P1 meets a new claim with a healthy doubt and builds a mental model of it before P1 answers.",
            "P1 does not race to a decision: a difficult choice gets slow, stubborn work and a control of each number.",
            "P1 says no at first. He says yes after he has seen the earlier case, and then his reasons come.",
            "P1 lays out the options but does not say which one she prefers. Ask her directly which she would pick.",
            good,
        ]
        for text in fine { XCTAssertNil(PersonReadWords.banned(in: text), text) }
    }

    func testAWorkWordThatOnlyLooksLikeAWordAboutAgeIsNotOnTheList() {
        XCTAssertNil(PersonReadWords.banned(in: "P1 treats a running cost as something to retire later, after a cheaper way is proved."))
        XCTAssertNil(PersonReadWords.banned(in: "P1 retires an old plan only when the new one has run once."))
        XCTAssertEqual(PersonReadWords.banned(in: "P1 is close to retirement and decides slowly.")?.kind, .age)
        XCTAssertEqual(PersonReadWords.banned(in: "P1 is about to retire.")?.kind, .age)
        XCTAssertEqual(PersonReadWords.banned(in: "P1 is a retiree.")?.kind, .age)
    }

    // MARK: Another person

    func testTheNameOfAnotherPersonDropsThePoint() {
        let e = evidence()
        XCTAssertTrue(e.names.isSuperset(of: ["Ana Ruiz", "Lee Park"]))
        let whole = PersonReadRules.verify(PersonReadDraft(points: [insight("P1 says yes only after ana ruiz has said yes.")]), evidence: e)
        XCTAssertEqual(whole.dropped.map(\.reason), [.otherPerson])
        XCTAssertEqual(whole.dropped.first?.detail, "Ana Ruiz")
        XCTAssertEqual(reason(insight("P1 waits until Ruiz agrees, and then P1 agrees."), e), .otherPerson)
        XCTAssertEqual(reason(insight("P1 hears Lee's plan first."), e), .otherPerson)
        let advice = PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's words.", say: "Ask what Park thinks.", restsOn: "T1")
        XCTAssertEqual(reason(advice, e, others: [insight(good)]), .otherPerson)
        // A word that starts a sentence and is also an ordinary word is no name, and the person's own name is no
        // other person.
        XCTAssertNil(reason(insight("P1 says: \"Park it for now.\" Park the idea and P1 comes back to it."), e))
        XCTAssertNil(PersonReadRules.otherPerson(in: "Carter decides late, and what Sam hears first counts most.", evidence: e))
        XCTAssertNil(PersonReadRules.otherPerson(in: "P1 leaves the lee side of a plan alone.", evidence: e))
    }

    func testAnotherPersonsNameAtTheStartOfASentenceDropsThePointToo() {
        let e = evidence()
        XCTAssertEqual(reason(insight("Ruiz agrees first, and then P1 agrees."), e), .otherPerson)
        XCTAssertEqual(reason(insight("P1 waits. Lee decides, and P1 follows."), e), .otherPerson)
        XCTAssertEqual(reason(insight("Ana's yes comes before the yes of P1."), e), .otherPerson)
        XCTAssertEqual(reason(insight("P1 says it plainly: \"Ruiz will not like it.\""), e), .otherPerson, "after a colon and a quote mark too")
        XCTAssertEqual(PersonReadRules.otherPerson(in: "Ruiz agrees first, and then P1 agrees.", evidence: e), "Ruiz")
        let advice = PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's words.", say: "Ana should hear it first.", restsOn: "T1")
        XCTAssertEqual(reason(advice, e, others: [insight(good)]), .otherPerson)
    }

    func testAFirstNameThatIsAlsoAnOrdinaryWordIsNoNameAtTheStartOfASentence() {
        let firsts = ["Will", "Mark", "May", "Grant", "Bill", "Art", "Chase", "Rich", "Dawn", "Hope", "Faith", "Joy", "Frank", "Sue", "Rob", "Pat", "Drew"]
        let e = evidence { f in f.more = firsts.map { ReadFixture.person("\($0) Voss") } }
        XCTAssertTrue(e.names.contains("Will Voss") && e.names.contains("Drew Voss"))
        let asWords = [
            "Will P1 agree? Only after P1 has seen the numbers.", "Mark the date, and P1 holds to it.", "May is when P1 plans the year.",
            "Grant P1 the point and move on.", "Bill the work by the hour and P1 agrees.", "Art is not what P1 asks for; P1 asks for the count.",
            "Chase the answer once, not twice.", "Rich detail wins P1 over.", "Dawn calls suit P1.", "Hope is no plan for P1.",
            "Faith in a plan comes after the numbers for P1.", "Joy shows when the plan lands.", "Frank answers work best with P1.",
            "Sue is a word that P1 does not use lightly.", "Rob a plan of its detail and P1 says no.", "Pat answers lose P1.",
            "Drew a line early: P1 said no twice.",
        ]
        XCTAssertEqual(asWords.count, firsts.count)
        for text in asWords { XCTAssertNil(PersonReadRules.otherPerson(in: text, evidence: e), text) }
        XCTAssertNil(reason(insight("P1 waits for the count. Will P1 agree without it? No."), e), "also after the first sentence")
        // Inside a sentence the capital says that it is the name, as before.
        XCTAssertEqual(PersonReadRules.otherPerson(in: "P1 asks what Will thinks before P1 decides.", evidence: e), "Will")
        XCTAssertEqual(PersonReadRules.otherPerson(in: "P1 waits for Mark.", evidence: e), "Mark")
        XCTAssertEqual(PersonReadRules.otherPerson(in: "P1 hears Hope's plan first.", evidence: e), "Hope's")
        // The whole name is a name anywhere, and the surname is no ordinary word.
        XCTAssertEqual(PersonReadRules.otherPerson(in: "Mark Voss decides, and P1 follows.", evidence: e), "Mark Voss")
        XCTAssertEqual(PersonReadRules.otherPerson(in: "Voss decides, and P1 follows.", evidence: e), "Voss")
        // A short name that is a small word of a sentence: no point is lost to "An", "Do", or "So".
        let short = evidence { f in f.more = ["An Tran", "Do Kim", "So Vann", "Long Vu"].map { ReadFixture.person($0) } }
        for text in ["An early yes from P1 is no yes.", "Do not push P1 for a date.", "So P1 waits. To P1, a date is a promise.", "Long answers lose P1."] {
            XCTAssertNil(PersonReadRules.otherPerson(in: text, evidence: short), text)
        }
        XCTAssertEqual(PersonReadRules.otherPerson(in: "P1 asks what An thinks.", evidence: short), "An")
        XCTAssertEqual(PersonReadRules.otherPerson(in: "Tran decides, and P1 follows.", evidence: short), "Tran")
        // Each word of the list is one that a sentence can start with as a word.
        XCTAssertTrue(PersonReadRules.sentenceStartWords.isSuperset(of: firsts.map { $0.lowercased() }))
        XCTAssertTrue(PersonReadRules.sentenceStartWords.isDisjoint(with: ["sam", "ana", "lee", "ruiz", "carter", "avery", "webb"]))
    }

    // MARK: The cited lines

    func testACitedIdThatIsNoLineOfThePersonComesOffItsPoint() {
        let e = evidence()
        XCTAssertEqual(PersonReadRules.ids(["c1l1", "C2L1, [C3L2]", "C1L1", "the first call", "M4", "C7"]), ["C1L1", "C2L1", "C3L2"])
        let checked = PersonReadRules.verify(PersonReadDraft(points: [insight(good, ["C1L1", "c2l1, [C3L2]", "C99L1", "C1L9", "M3", "the third call", ""])]), evidence: e)
        XCTAssertEqual(checked.kept.first?.cites, ["C1L1", "C2L1", "C3L2"], "the real ids stay, in one form")
        XCTAssertEqual(checked.removed, 4)
        XCTAssertTrue(checked.dropped.isEmpty)
        // An id of a call that the budget left out is no line of the pack.
        let four = e.fitted(to: e.conversations.prefix(4).map(\.characters).reduce(0, +))
        let fewer = PersonReadRules.verify(PersonReadDraft(points: [insight(good, ["C1L1", "C2L1", "C3L1", "C4L1"])]), evidence: four)
        XCTAssertEqual(fewer.kept.first?.cites, ["C3L1", "C4L1"])
        XCTAssertEqual(fewer.removed, 2)
    }

    func testAPointWithLinesFromFewerThanTwoCallsIsNotShown() {
        let e = evidence()
        XCTAssertEqual(PersonReadRules.floorCalls, 2)
        XCTAssertEqual(reason(insight(good, ["C1L1", "C1L2"]), e), .fewCalls(1))
        XCTAssertEqual(reason(insight(good, ["C1L1", "C99L4"]), e), .fewCalls(1), "counted after the ids that are no line came off")
        XCTAssertEqual(reason(insight(good, []), e), .fewCalls(0))
        XCTAssertEqual(reason(insight(good, ["C1L1"], id: "H", section: nil), e), .fewCalls(1), "the headline too")
        XCTAssertNil(reason(insight(good, ["C1L1", "C2L2"]), e))
        XCTAssertEqual(PersonReadDrop.Reason.fewCalls(1).words, "lines of this person from 1 call, not 2")
        XCTAssertEqual(PersonReadDrop.Reason.fewCalls(0).kind, "fewCalls")
    }

    func testAnAdvicePointRestsOnAnInsightThatIsShown() {
        let e = evidence()
        let base = insight(good)
        func advice(_ rests: String?, others: [PersonReadDraft.Point]? = nil) -> PersonReadDrop.Reason? {
            reason(PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's own words.", restsOn: rests), e, others: others ?? [base])
        }
        XCTAssertNil(advice("T1"))
        XCTAssertNil(advice("t1 "))
        XCTAssertNil(advice("H", others: [insight(good, id: "H", section: nil)]), "the headline is an insight")
        XCTAssertEqual(advice(nil), .freeTip)
        XCTAssertEqual(advice("T9"), .freeTip)
        XCTAssertEqual(advice("A1"), .freeTip, "advice rests on an insight, not on advice")
        // The insight is not shown: the advice goes with it.
        XCTAssertEqual(advice("T1", others: [insight(good, ["C1L1"])]), .restsOnDropped)
        let checked = PersonReadRules.verify(PersonReadDraft(points: [
            insight(good, ["C1L1"]), PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Wait for the plan in P1's own words.", restsOn: "T1"),
        ]), evidence: e)
        XCTAssertTrue(checked.kept.isEmpty)
        XCTAssertEqual(checked.dropped.map(\.point.id), ["T1", "A1"], "in the order of the answer")
    }

    // MARK: The owner's hand

    func testWhatTheOwnerSaidIsNotRightDoesNotComeBack() {
        var e = evidence()
        e.notTrue = ["A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying the plan back in other words."]
        XCTAssertEqual(reason(insight("A short yes from P1 means that P1 is listening and not agreeing; P1 agrees by saying the plan back in other words."), e), .notRight)
        XCTAssertNil(reason(insight("P1 weighs what a change costs the people who do the work before what it gives."), e))
        XCTAssertLessThan(PersonReadWords.likeness(good, "P1 weighs the cost to the team before the gain."), 0.3)
    }

    // MARK: The read

    func testP1BecomesTheFirstNameAndTheOwnerBecomesYouOnlyAtTheEnd() {
        XCTAssertEqual(PersonReadRules.named("A short yes from P1 means P1 is listening; P1's yes comes later.", first: "Sam"),
                       "A short yes from Sam means Sam is listening; Sam's yes comes later.")
        // The writer says "you"; a sentence that names the Owner anyway is put right.
        XCTAssertEqual(PersonReadRules.named("the Owner's plan gets a no from P1 when the Owner is vague.", first: "Sam"), "Your plan gets a no from Sam when you are vague.")
        XCTAssertEqual(PersonReadRules.named("P1 tells the Owner no when the Owner has no number.", first: "Sam"), "Sam tells you no when you have no number.")
    }

    func testTheReadHasItsSectionsItsLinesAndItsLinks() throws {
        let e = evidence()
        let draft = PersonReadDraft(points: [
            insight("P1 decides only after P1 has seen the earlier case.", ["C1L1", "C2L1", "C3L1", "C4L1"], id: "H", section: nil),
            insight(good, ["C1L2", "C2L2", "C3L2", "C4L1", "C77L1"], id: "T1"),
            insight("P1 asks who has done it before P1 asks what it costs.", ["C2L1", "C3L1", "C4L1"], id: "E1", section: .engages),
            PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Take a yes from P1 only after P1 has said the plan back to the Owner.", say: "Ask P1: how would you put it?", restsOn: "T1"),
        ])
        let checked = PersonReadRules.verify(draft, evidence: e)
        XCTAssertTrue(checked.dropped.isEmpty, "\(checked.dropped.map(\.reason))")
        let brief = try XCTUnwrap(PersonReadRules.brief(from: checked.kept, evidence: e, now: ReadFixture.now))
        XCTAssertEqual(brief.style, 3)
        XCTAssertEqual(brief.headline, "Sam decides only after Sam has seen the earlier case.")
        XCTAssertEqual(brief.headlineMoments?.count, 4)
        XCTAssertEqual(brief.calls, 6)
        XCTAssertEqual(brief.sections.map(\.title), ["How Sam thinks", "How they engage", "How to engage them"])
        let t1 = brief.sections[0].points[0], a1 = brief.sections[2].points[0]
        XCTAssertEqual(t1.calls, 4, "Seen in 4 calls: counted from the lines that are real")
        XCTAssertEqual(t1.moments?.count, 4)
        XCTAssertEqual(t1.moments?.first, e.table["C1L2"]?.pointer)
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
        let all = ["C1L1", "C1L2", "C2L1", "C2L2", "C3L1", "C3L2", "C4L1", "C4L2"].compactMap { e.table[$0] }
        let kept = PersonReadRules.pointers(all)
        XCTAssertEqual(kept.count, 6)
        XCTAssertEqual(Set(kept.prefix(4).map(\.callID)).count, 4, "one of each call before a second of any")
    }

    func testAReadShowsWithAHeadlineOrOneSectionWithAPoint() throws {
        let e = evidence()
        let headline = try XCTUnwrap(PersonReadRules.brief(from: [insight(good, id: "H", section: nil)], evidence: e, now: ReadFixture.now))
        XCTAssertEqual(headline.headline, PersonReadRules.named(good, first: "Sam"))
        XCTAssertTrue(headline.sections.isEmpty)
        XCTAssertTrue(headline.shows(ofOwner: false))
        // One section and no insight that can be the headline: the read shows with no headline.
        let one = try XCTUnwrap(PersonReadRules.brief(from: [insight("P1 holds people to the date they gave.", id: "X1", section: .expects)], evidence: e, now: ReadFixture.now))
        XCTAssertEqual(one.headline, "")
        XCTAssertNil(one.headlineMoments)
        XCTAssertEqual(one.sections.map(\.title), ["What they expect"])
        XCTAssertTrue(one.shows(ofOwner: false))
        XCTAssertNil(PersonReadRules.brief(from: [], evidence: e, now: ReadFixture.now), "no point, no read")
    }

    func testWithNoHeadlineTheFirstInsightOfHowThePersonThinksIsTheHeadline() throws {
        let e = evidence()
        let draft = PersonReadDraft(points: [
            insight(good, id: "T1"), insight("P1 asks who has done it before P1 asks what it costs.", id: "T2"),
            insight("P1 names the risk first and the gain second.", id: "E1", section: .engages),
            PersonReadDraft.Point(id: "A1", section: .toEngage, text: "Take a yes from P1 only after P1 has said the plan back.", restsOn: "T1"),
        ])
        let brief = try XCTUnwrap(PersonReadRules.brief(from: PersonReadRules.verify(draft, evidence: e).kept, evidence: e, now: ReadFixture.now))
        XCTAssertEqual(brief.headline, PersonReadRules.named(good, first: "Sam"))
        XCTAssertEqual(brief.sections.map(\.title), ["How Sam thinks", "How they engage", "How to engage them"])
        XCTAssertEqual(brief.sections[0].points.count, 1, "it left its section")
        XCTAssertEqual(brief.sections[2].points[0].restsOn, PersonBrief.Point.id(of: brief.headline), "the advice still names it")
        // The only insight: it is the headline, and the read has no section.
        let only = try XCTUnwrap(PersonReadRules.brief(from: [insight(good, id: "T1")], evidence: e, now: ReadFixture.now))
        XCTAssertEqual(only.headline, PersonReadRules.named(good, first: "Sam"))
        XCTAssertTrue(only.sections.isEmpty)
    }
}
