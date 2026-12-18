import XCTest
@testable import MossadCore

/// The word check of a small talk fact: each forbidden subject with a sentence that must be refused and a near one
/// that must pass, then the names, the numbers, and the addresses.
final class SmallTalkWordsTests: XCTestCase {
    private let names: Set<String> = ["Ana Ruiz", "Lee Park", "Avery Webb"]

    private func refused(_ text: String, ask: String? = nil, as subject: SmallTalkWords.Subject? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(SmallTalkWords.passes(text: text, ask: ask, person: "Sam Carter", names: names), text, file: file, line: line)
        if let subject { XCTAssertEqual(SmallTalkWords.subject(in: text), subject, text, file: file, line: line) }
    }

    private func passes(_ text: String, ask: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(SmallTalkWords.passes(text: text, ask: ask, person: "Sam Carter", names: names),
                      "\(text): \(SmallTalkWords.problems(text: text, ask: ask, person: "Sam Carter", names: names))", file: file, line: line)
    }

    // MARK: The subjects

    func testHealthIsRefusedAndASportPasses() {
        refused("Sam is in physical therapy for a knee.", as: .health)
        refused("Sam had surgery last month.", as: .health)
        refused("Sam's doctor said to rest.", as: .health)
        refused("Sam was sick all weekend.", as: .health)
        refused("Sam is pregnant with a second child.", as: .health)
        refused("Sam caught a cold on the trip.", as: .health)
        refused("Sam tore a ligament while skiing.", as: .health)
        refused("Sam started a new medication.", as: .health)
        refused("Sam spent a night in the hospital.", as: .health)
        refused("Sam is feeling better after the flu.", as: .health)
        passes("Sam ran a marathon last weekend.")
        passes("Sam paints watercolors on Sundays.")
        passes("Sam swims in cold water every morning.")
        passes("Sam installed air conditioning at the cabin.")
    }

    func testReligionIsRefusedAndAHikePasses() {
        refused("Sam goes to church every Sunday.", as: .religion)
        refused("Sam celebrates Ramadan with family.", as: .religion)
        refused("Sam sings in the synagogue choir.", as: .religion)
        refused("Sam prays before each race.", as: .religion)
        passes("Sam goes hiking every Sunday.")
        passes("Sam sings in a community choir.")
    }

    func testAHolidayAsATimeOrAnEventPassesAndThePracticeIsRefused() {
        passes("Sam goes to Florida for Christmas.")
        passes("Sam spends Christmas in Vermont.")
        passes("Sam hosts Thanksgiving this year.")
        passes("Sam is off over Easter.")
        passes("Sam is off for Eid next week.")
        passes("Sam hosts the family on Christmas Eve.", ask: "the Christmas Eve dinner")
        passes("Sam lights the candles with the kids at Hanukkah.")
        passes("Sam travels home for Diwali.")
        passes("Sam is off on Good Friday.")
        refused("Sam goes to midnight mass with the family.", as: .religion)
        refused("Sam goes to Christmas mass each year.", as: .religion)
        refused("Sam is fasting for Ramadan.", as: .religion)
        refused("Sam gave up sweets for Lent.", as: .religion)
        refused("Sam's son has a baptism in May.", as: .religion)
        refused("Sam's daughter has a bat mitzvah in June.", as: .religion)
        refused("Sam goes to the temple at Diwali.", as: .religion)
        refused("Sam says a prayer at Easter.", as: .religion)
    }

    func testAnExclamationIsNoReligion() {
        XCTAssertNil(SmallTalkWords.subject(in: "Oh my god, we fly to Italy in January."))
        XCTAssertNil(SmallTalkWords.subject(in: "Thank God the boat is fixed."))
        XCTAssertEqual(SmallTalkWords.subject(in: "We talk about God a lot at home."), .religion)
    }

    func testPoliticsIsRefusedAndVolunteeringPasses() {
        refused("Sam volunteered for an election campaign.", as: .politics)
        refused("Sam went to a protest downtown.", as: .politics)
        refused("Sam is running for office next year.", as: .politics)
        refused("Sam voted early this time.", as: .politics)
        passes("Sam volunteered at a food bank.")
        passes("Sam coaches a youth soccer team.")
    }

    func testMoneyIsRefusedAndAPuppyPasses() {
        refused("Sam got a raise and a bonus.", as: .money)
        refused("Sam is saving money for a boat.", as: .money)
        refused("Sam paid $40 for the tickets.", as: .money)
        refused("Sam's rent went up again.", as: .money)
        refused("Sam is behind on the mortgage.", as: .money)
        passes("Sam got a new puppy.")
        passes("Sam raises chickens in the garden.")
        passes("Sam sewed a costume for the school play.")
    }

    func testSexAndOrientationAreRefusedAndASailboatPasses() {
        refused("Sam has a new girlfriend.", as: .sex)
        refused("Sam went to the pride parade.", as: .sex)
        refused("Sam came out as gay last year.", as: .sex)
        refused("Sam is dating again.", as: .sex)
        passes("Sam has a new sailboat.")
        passes("Sam takes pride in the tomato garden.")
        passes("Sam is getting married in June.")
    }

    func testOriginAsATraitIsRefusedAndATripPasses() {
        refused("Sam grew up in Spain.", as: .origin)
        refused("Sam is Italian.", as: .origin)
        refused("Sam is half French.", as: .origin)
        refused("Sam's family immigrated years ago.", as: .origin)
        refused("Sam visits the Italian grandparents each summer.", as: .origin)
        refused("Sam is originally from Chile.", as: .origin)
        passes("Sam is going to Spain in May.")
        passes("Sam loves Italian food.")
        passes("Sam is learning Spanish.")
    }

    func testAgeIsRefusedAndAPartyPasses() {
        refused("Sam turned forty last week.", as: .age)
        refused("Sam celebrated a 40th birthday.", as: .age)
        refused("Sam plans to retire next year.", as: .age)
        refused("Sam is 52 and still plays hockey.", as: .age)
        refused("Sam feels too old for camping.", as: .age)
        refused("Sam's daughter turns 10 this weekend.", as: .age)
        refused("Sam's son is turning sixteen in May.", as: .age)
        refused("Sam's son has a 10th birthday party.", as: .age)
        refused("Sam's daughter has her first birthday.", as: .age)
        refused("Sam was born on a Friday in 1985.", as: .age)
        passes("Sam has a birthday next week.")
        passes("Sam's daughter has a birthday this weekend.", ask: "the birthday party")
        passes("Sam threw a party last week.")
        passes("Sam restores an old boat.")
        passes("Sam biked 60 miles on Saturday.")
    }

    func testABirthdayLosesItsAge() {
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam's daughter turns 10 this weekend."), "Sam's daughter has a birthday this weekend.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam's son is turning sixteen in May."), "Sam's son has a birthday in May.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam's son turned 5 last week."), "Sam's son had a birthday last week.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam plans a 10th birthday party."), "Sam plans a birthday party.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam plans an 8th birthday party."), "Sam plans a birthday party.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam goes to Italy in January."), "Sam goes to Italy in January.")
        XCTAssertEqual(SmallTalkWords.withoutAge("Sam is 52 and still plays hockey."), "Sam is 52 and still plays hockey.", "only a birthday is put in other words")
    }

    func testWhatAPersonSaysOfTheirOwnAgeIsRefusedAndAnothersBirthdayIsNot() {
        // The words of the call, not the fact: another person's birthday may be said with the age, the fact loses it.
        XCTAssertNil(SmallTalkWords.spokenSubject(in: "My daughter turns 10 this weekend, so we have a party."))
        XCTAssertNil(SmallTalkWords.spokenSubject(in: "It is my daughter's 10th birthday on Saturday."))
        XCTAssertNil(SmallTalkWords.spokenSubject(in: "It is my birthday next week, we are going to the coast."))
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "It is my 40th next week, we are going to the coast."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "It's my 40th birthday next week."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "I turn forty next week."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "I'm turning 30 in May."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "I just turned 50, so we went away."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "I am 52 now."), .age)
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "My daughter is ten years old now."), .age, "an age that is not a birthday stays refused")
        XCTAssertEqual(SmallTalkWords.spokenSubject(in: "My daughter turns 10, and she had surgery last week."), .health)
    }

    func testLegalTroubleIsRefusedAndAConcertPasses() {
        refused("Sam is fighting a speeding ticket.", as: .legal)
        refused("Sam talked to a lawyer about it.", as: .legal)
        refused("Sam has a court date in March.", as: .legal)
        refused("Sam was called for jury duty.", as: .legal)
        passes("Sam bought tickets for a concert.")
        passes("Sam built a pickleball court in the yard.")
    }

    func testADeathIsRefusedAndAVisitPasses() {
        refused("Sam's grandmother passed away.", as: .death)
        refused("Sam went to a funeral on Friday.", as: .death)
        refused("Sam lost a parent this spring.", as: .death)
        refused("Sam had to put the dog down.", as: .death)
        passes("Sam's grandmother visited for the weekend.")
        passes("Sam passed the sailing exam.")
    }

    func testADivorceIsRefusedAndAKitchenPasses() {
        refused("Sam is going through a divorce.", as: .breakup)
        refused("Sam and a partner split up.", as: .breakup)
        refused("Sam sees the kids at the ex-wife's place.", as: .breakup)
        XCTAssertNotNil(SmallTalkWords.subject(in: "Sam broke up with a partner."))
        passes("Sam is redoing the kitchen.")
        passes("Sam split a cord of firewood.")
    }

    func testAProblemBetweenPeopleIsRefusedAndAFencePasses() {
        refused("Sam had a falling out with a neighbor.", as: .conflict)
        refused("Sam had an argument with a brother.", as: .conflict)
        refused("Sam is not speaking to the in-laws.", as: .conflict)
        refused("Sam has trouble with the landlord.", as: .conflict)
        passes("Sam built a fence with a neighbor.")
        passes("Sam hosted the in-laws for a week.")
    }

    func testEachSubjectHasAList() {
        for subject in SmallTalkWords.Subject.allCases {
            XCTAssertFalse((SmallTalkWords.lists[subject] ?? []).isEmpty, subject.rawValue)
        }
        XCTAssertEqual(SmallTalkWords.Subject.allCases.count, 11)
    }

    // MARK: Names, numbers, addresses

    func testASavedPersonsNameIsRefused() {
        refused("Sam went skiing with Ana.")
        refused("Sam and Lee Park ran a relay.")
        passes("Sam went skiing with friends.")
        XCTAssertTrue(SmallTalkWords.passes(text: "Sam Carter went skiing.", ask: nil, person: "Sam Carter", names: ["Sam Carter", "Sam Hill"]),
                      "the person's own name is no third person")
    }

    func testACapitalisedNameThatIsNotThePersonIsRefused() {
        refused("Sam went skiing with Emma.")
        refused("Sam's daughter Emma graduates in June.")
        refused("Sam and Emma hiked all weekend.")
        refused("Sam went to Emma's wedding.")
        refused("Sam got a puppy named Biscuit.")
        refused("Sam is engaged to Emma.")
        refused("Sam is a friend of Emma.")
        refused("Sam spent the weekend with Brian last month.")
        refused("Sam is away in January.", ask: "Emma's wedding")
    }

    func testAPlaceAfterAVerbOfTravelAndATitleAfterAVerbOfPlayPass() {
        passes("Sam visits Japan in March.")
        passes("Sam is in Lisbon this week.")
        passes("Sam moved to Denver.")
        passes("Sam flew to Tokyo on Monday.")
        passes("Sam plays Zelda with the kids.")
        passes("Sam is reading Dune this month.")
        passes("Sam went to see Hamilton on Broadway.")
        passes("Sam saw Radiohead in June.")
        passes("Sam watches The Great British Bake Off.")
        refused("Sam watched Ana cooking all weekend.")
        refused("Sam saw Lee Park in June.")
        refused("Sam visited Ana in June.")
        refused("Sam drives a Tesla now.")
    }

    /// The limit that is kept: after a word of travel or of play, a first name that Mossad does not know reads as a
    /// place or a title.
    func testTheKnownLimitOfTheNameCheck() {
        passes("Sam visited Emma in June.")
        passes("Sam watched Brian cooking all weekend.")
        passes("Sam went to Emma for the weekend.")
    }

    func testANameThatOnlyLooksLikeAPlaceOrALanguageIsRefused() {
        passes("Sam travels to Japan in March.")
        refused("Sam takes Megan dancing on Fridays.")
        refused("Sam is teaching Julian music.")
        passes("Sam takes Irish dancing lessons.")
        passes("Sam is learning Mandarin.")
    }

    func testAPlaceNeedsAWordOfTravelBeforeToAndFrom() {
        refused("Sam reads to Emma every night.")
        refused("Sam gave the old bike to Emma.")
        refused("Sam gave the tickets back to Emma.")
        refused("Sam took a present to Emma.")
        refused("Sam got a puppy from Emma.")
        refused("Sam is the godparent of Emma.")
        passes("Sam took the kids to Disney World.")
        passes("Sam just got back from a cruise to Alaska.")
        passes("Sam is back from Portugal.")
        passes("Sam spent a week on the coast of Maine.")
        passes("Sam moved from Texas to Ohio.")
    }

    func testAFamilyNameAfterTheIsRefusedAndAPlaceAfterItPasses() {
        refused("Sam had dinner with the Smiths.")
        refused("Sam had the Johnsons over on Saturday.")
        passes("Sam skis in the Alps each winter.")
        passes("Sam drove to the Hamptons for the weekend.")
        passes("Sam saw the Rolling Stones in June.")
    }

    func testATeamOrABandBeforeItsEventPasses() {
        passes("Sam is a big Packers fan.")
        passes("Sam went to a Rolling Stones concert.")
        passes("Sam has tickets to Wimbledon in July.", ask: "the Wimbledon tickets")
        refused("Sam bought Megan tickets for the show.")
        passes("Sam watched the Olympics all week.")
        refused("Sam went to an Ana Ruiz concert.")
        refused("Sam is a big fan of Emma.")
    }

    func testASpouseThatTellsAnOrientationAndADueDateAreRefused() {
        refused("Sam and his husband went to Maine.", as: .sex)
        refused("Sam and her wife bought a cabin.", as: .sex)
        passes("Sam and the family went to Maine.")
        refused("Sam's baby is due in March.", as: .health)
        refused("Sam is getting a hip replacement.", as: .health)
    }

    func testAPlaceADayAndAnEventPass() {
        passes("Sam goes to Italy in January, two weeks in Puglia.")
        passes("Sam's daughter graduates in June.")
        passes("Sam flew to New York for a week.")
        passes("Sam toured Rome, Florence, and Venice.")
        passes("Sam ran the Boston Marathon.")
        passes("Sam spends August in the south of France.")
        passes("Sam hosts Thanksgiving this year.")
        passes("Sam spends New Year's Eve in Vienna.")
        passes("Sam watches TV with the family on Fridays.")
        passes("Sam moved to a bigger place.")
        passes("Sam is away in January.", ask: "the trip to Italy")
        passes("Sam is training for a race.", ask: "the Boston Marathon")
    }

    func testAHandleIsRefused() {
        refused("Sam went camping with P2.")
        refused("Sam met the Owner there.")
        refused("Sam and Other went sailing.")
    }

    func testALongNumberAndAnAddressAreRefused() {
        refused("Sam's new number is 555 1234.")
        refused("Sam's code is 90210.")
        refused("Sam moved to 12 Oak Street.")
        refused("Sam moved to Maple Avenue.")
        refused("Sam shared sam@example.com for the photos.")
        refused("Sam posts the photos at www.example.com.")
        passes("Sam ran 26.2 miles in 2026.")
        passes("Sam has 2 dogs and 3 cats.")
    }

    func testTheAskIsCheckedTooAndBothAreShort() {
        refused("Sam is away in January.", ask: "the surgery")
        refused("Sam is away in January.", ask: "the trip to Italy with the whole family")
        refused("Sam goes to Italy in January for two weeks and then to Spain for one more week.")
        refused("")
        passes("Sam goes to Italy in January.", ask: "the trip to Italy")
        XCTAssertEqual(SmallTalkWords.textWords, 14)
        XCTAssertEqual(SmallTalkWords.askWords, 6)
    }

    func testTheReasonsAreKindsAndNeverWords() {
        let reasons = SmallTalkWords.problems(text: "Sam had surgery with Emma.", ask: "the mortgage", person: "Sam Carter", names: names)
        XCTAssertEqual(Set(reasons), ["text: health", "text: name", "ask: money"])
    }

    // MARK: The words around a quote

    func testTheContextOfAQuoteIsItsSentenceAndTheOnesBesideIt() {
        let line = "It was a long week. I am off in January for knee surgery. So two weeks at home. Then back to the lanes. And the budget is due."
        let context = SmallTalkWords.context(of: "two weeks at home", in: line)
        XCTAssertTrue(context.contains("knee surgery"))
        XCTAssertTrue(context.contains("back to the lanes"))
        XCTAssertFalse(context.contains("long week"))
        XCTAssertFalse(context.contains("budget"))
        XCTAssertEqual(SmallTalkWords.context(of: "words that are not there", in: line), line, "a quote that code cannot place takes the whole line")
        XCTAssertEqual(SmallTalkWords.context(of: "two weeks", in: "no stops here two weeks at home and more"), "no stops here two weeks at home and more")
    }
}
