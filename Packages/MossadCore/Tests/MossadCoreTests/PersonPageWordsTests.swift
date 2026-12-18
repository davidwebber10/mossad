import XCTest
@testable import MossadCore

/// The words the person page says about its marks: what VoiceOver reads for a dial, the week bars, and a phrase,
/// the label that opens a point's proof, and the small formats.
final class PersonPageWordsTests: XCTestCase {
    private let calendar = PersonPageWorld.calendar
    private let now = PersonPageWorld.now

    private func dial(person: Double?, owner: Double?, leans: PersonaDial.Side?, help: String? = nil) -> PersonaDial {
        PersonaDial(id: "order", left: "Answer first", right: "Path first", person: person, owner: owner, leans: leans, traitID: person == nil ? nil : "t", help: help)
    }

    // MARK: A dial

    func testADialSaysTheTwoEndsThenEachLean() {
        XCTAssertEqual(PersonPageWords.dial(dial(person: 0.14, owner: 0.74, leans: .left), first: "Sam"),
                       "Answer first to path first. Sam leans to answer first. You lean to path first.")
        XCTAssertEqual(PersonPageWords.dial(dial(person: 0.8, owner: 0.2, leans: .right), first: "Sam"),
                       "Answer first to path first. Sam leans to path first. You lean to answer first.")
    }

    func testADialWithNoDotSaysNotKnownAndNeverALean() {
        XCTAssertEqual(PersonPageWords.dial(dial(person: nil, owner: nil, leans: nil), first: "Sam"), "Answer first to path first. Not known yet for Sam.")
        XCTAssertEqual(PersonPageWords.dial(dial(person: nil, owner: 0.3, leans: nil), first: "Sam"),
                       "Answer first to path first. Not known yet for Sam. You lean to answer first.")
    }

    func testAnEvenSplitIsTheMiddle() {
        XCTAssertEqual(PersonPageWords.dial(dial(person: 0.5, owner: 0.5, leans: nil), first: "Sam"),
                       "Answer first to path first. Sam is in the middle. You are in the middle.")
    }

    func testADialWithNoRingSaysNothingOfTheOwner() {
        XCTAssertEqual(PersonPageWords.dial(dial(person: 0.14, owner: nil, leans: .left), first: "Sam"), "Answer first to path first. Sam leans to answer first.")
    }

    func testTheSettingOfADialIsSaidLast() {
        XCTAssertEqual(PersonPageWords.dial(dial(person: 0.14, owner: nil, leans: .left, help: "In your 1:1s"), first: "Sam"),
                       "Answer first to path first. Sam leans to answer first. In your 1:1s.")
    }

    // MARK: The week bars

    private func pulse(_ weeks: [Int], words: String? = nil) -> PersonPulse {
        let starts = weeks.indices.map { now.addingTimeInterval(Double($0 - weeks.count + 1) * 7 * 86_400) }
        return PersonPulse(weeks: weeks, weekStarts: starts, state: .none, stateWords: words)
    }

    func testTheBarsSayTheMeetingsTheWeeksAndTheState() {
        var weeks = [Int](repeating: 1, count: 26)
        weeks[3] = 0
        weeks[9] = 3
        XCTAssertEqual(PersonPageWords.weeks(pulse(weeks, words: "In rhythm · 6 weeks in a row")),
                       "The last 26 weeks: 27 meetings, in 25 of the weeks. In rhythm, 6 weeks in a row.")
    }

    func testTheBarsWithNoStateAndOneMeeting() {
        var weeks = [Int](repeating: 0, count: 26)
        weeks[25] = 1
        XCTAssertEqual(PersonPageWords.weeks(pulse(weeks)), "The last 26 weeks: 1 meeting, in 1 of the weeks.")
        XCTAssertEqual(PersonPageWords.weeks(pulse([Int](repeating: 0, count: 26))), "The last 26 weeks: no meetings.")
    }

    func testABarIsItsPartOfTheBusiestWeekAndAWeekWithNoneIsNoBar() {
        XCTAssertEqual(PersonPageWords.barHeights([1, 0, 3, 2]), [1.0 / 3, 0, 1, 2.0 / 3])
        XCTAssertEqual(PersonPageWords.barHeights([0, 0]), [0, 0])
        XCTAssertEqual(PersonPageWords.barHeights([]), [])
    }

    func testAMonthLabelRightBeforeTheNextGivesWay() {
        let labels: [(index: Int, text: String)] = [(0, "Jul"), (1, "Aug"), (5, "Sep"), (9, "Oct")]
        XCTAssertEqual(PersonPageWords.axis(labels).map(\.text), ["Aug", "Sep", "Oct"])
        XCTAssertEqual(PersonPageWords.axis([(0, "Jul"), (2, "Aug")]).map(\.index), [0, 2])
        XCTAssertEqual(PersonPageWords.axis([(3, "Jul")]).map(\.text), ["Jul"])
        XCTAssertTrue(PersonPageWords.axis([]).isEmpty)
    }

    // MARK: A phrase

    func testAPhraseSaysItsWordsAndItsCount() {
        XCTAssertEqual(PersonPageWords.phrase(SignaturePhrase(text: "net-net", count: 41, meetings: 9, ratio: 8)), "net-net, said 41 times")
        XCTAssertEqual(PersonPageWords.phrase(SignaturePhrase(text: "fair enough", count: 1, meetings: 1, ratio: 8)), "fair enough, said 1 time")
    }

    func testAPhraseSearchIsThePersonThenThePhrasesWords() {
        let query = PersonPageWords.phraseQuery(name: "Sam Carter", phrase: "what's the ask")
        XCTAssertEqual(query, "@Sam @Carter what's the ask")
        let parsed = ParsedQuery(query)
        XCTAssertEqual(parsed.person, ["sam", "carter"])
        XCTAssertEqual(parsed.words, ParsedQuery("what's the ask").words, "the phrase is the words to find, never a person or a tag")
        XCTAssertNil(parsed.tag)
    }

    func testAPhraseThatStartsWithAMarkOfTheSearchIsNoFilter() {
        let parsed = ParsedQuery(PersonPageWords.phraseQuery(name: "Sam Carter", phrase: "#hashtag that"))
        XCTAssertNil(parsed.tag)
        XCTAssertEqual(parsed.person, ["sam", "carter"])
    }

    // MARK: The proof of a point

    func testTheProofLabelIsTheCountThenTheMomentsThenNothing() {
        let proof = PersonPageData.Proof(callID: "c1", at: 72, day: now, words: "What does that compare with?", link: nil)
        XCTAssertEqual(PersonPageWords.proofLabel(PersonPageData.PointDetail(id: "r1", count: "in 6 of 30 calls", proofs: [proof], moments: 1)), "Seen in 6 of 30 calls")
        XCTAssertEqual(PersonPageWords.proofLabel(PersonPageData.PointDetail(id: "r1", count: nil, proofs: [proof, proof], moments: 2)), "2 moments")
        XCTAssertEqual(PersonPageWords.proofLabel(PersonPageData.PointDetail(id: "r1", count: nil, proofs: [proof], moments: 1)), "1 moment")
        XCTAssertNil(PersonPageWords.proofLabel(PersonPageData.PointDetail(id: "r1", count: nil, proofs: [], moments: 3)), "no line left to show is no label")
        XCTAssertNil(PersonPageWords.proofLabel(nil))
    }

    func testACountWithNoLineLeftStillSaysTheCount() {
        XCTAssertEqual(PersonPageWords.proofLabel(PersonPageData.PointDetail(id: "r1", count: "in 6 of 30 calls", proofs: [], moments: 2)), "Seen in 6 of 30 calls")
    }

    // MARK: Days and times

    func testADayHasItsYearOnlyInAnotherYear() {
        let thisYear = now.addingTimeInterval(-3 * 86_400), lastYear = now.addingTimeInterval(-200 * 86_400)
        XCTAssertEqual(PersonPageWords.day(thisYear, now: now, calendar: calendar), "Jan 12")
        XCTAssertEqual(PersonPageWords.day(lastYear, now: now, calendar: calendar), "Jun 29, 2026")
    }

    func testAMomentIsTheDayAndTheTimeInTheRecording() {
        let day = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(PersonPageWords.moment(day: day, at: 72.9, now: now, calendar: calendar), "Jan 12 · 01:12")
        XCTAssertEqual(PersonPageWords.moment(day: day, at: 3_725, now: now, calendar: calendar), "Jan 12 · 1:02:05")
        XCTAssertEqual(PersonPageWords.clock(0), "00:00")
    }

    // MARK: Small things

    func testEveryKindOfSmallTalkHasASymbol() {
        let symbols = SmallTalkFact.Kind.allCases.map(PersonPageWords.symbol)
        XCTAssertTrue(symbols.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(symbols).count, SmallTalkFact.Kind.allCases.count, "each kind reads as its own")
    }

    func testTheCallsBehindAnArchetype() {
        XCTAssertEqual(PersonPageWords.fromCalls(14), "From 14 calls.")
        XCTAssertEqual(PersonPageWords.fromCalls(1), "From 1 call.")
        XCTAssertNil(PersonPageWords.fromCalls(nil))
        XCTAssertNil(PersonPageWords.fromCalls(0), "unknown is not zero")
    }

    func testTheTwoNumbersOfATile() {
        let tile = PersonPageWords.tile(PersonPageData.Two(you: 4.2, them: 10.6), what: "cut-ins", unit: "per hour", first: "Sam")
        XCTAssertEqual(tile.value, "4 · 11")
        XCTAssertEqual(tile.label, "cut-ins: you · Sam, per hour")
        XCTAssertEqual(tile.spoken, "cut-ins per hour: you 4, Sam 11")
    }

    func testAPairIsReadWithItsKind() {
        let differs = PersonaPair(kind: .differs, text: "You open with the path. Sam asks for the answer first.", tip: "Say the answer first.", dimension: .order)
        let matches = PersonaPair(kind: .matches, text: "You both say no plainly.", tip: "A direct objection is safe here.", dimension: .objection)
        XCTAssertEqual(PersonPageWords.pair(differs), "You differ. You open with the path. Sam asks for the answer first. Say the answer first.")
        XCTAssertEqual(PersonPageWords.pair(matches), "You match. You both say no plainly. A direct objection is safe here.")
    }

    func testTheReadsAge() {
        let brief = PersonBrief(headline: "h", sections: [], calls: 30, updated: now.addingTimeInterval(-86_400))
        XCTAssertEqual(PersonPageWords.readSource(brief, now: now, calendar: calendar), "From 30 calls · updated Jan 14")
        XCTAssertEqual(PersonPageWords.readSource(PersonBrief(headline: "h", sections: [], calls: 1, updated: now), now: now, calendar: calendar), "From 1 call · updated today")
        XCTAssertEqual(PersonPageWords.readSource(PersonBrief(headline: "h", sections: [], calls: 0, updated: now), now: now, calendar: calendar), "Updated today")
    }

    // MARK: In place of a read

    func testTheLineInPlaceOfARead() {
        var page = PersonPageData(person: "id-sam", name: "Sam Carter", first: "Sam", showsRead: true)
        XCTAssertNil(PersonPageWords.readLine(page, waitsInSettings: true), "a page with no line says nothing")
        page.readNeeds = "Mossad needs more calls with Sam for a read: 3 of 5"
        XCTAssertEqual(PersonPageWords.readLine(page, waitsInSettings: false)?.text, "Mossad needs more calls with Sam for a read: 3 of 5.")
        XCTAssertEqual(PersonPageWords.readLine(page, waitsInSettings: true)?.settings, false, "under the bar, Settings cannot help")
        page.readNeeds = nil
        page.readComing = "The coach is reading your calls with Sam."
        let reading = PersonPageWords.readLine(page, waitsInSettings: false)
        XCTAssertEqual(reading?.text, "The coach is reading your calls with Sam.")
        XCTAssertEqual(reading?.settings, false)
        let waits = PersonPageWords.readLine(page, waitsInSettings: true)
        XCTAssertEqual(waits?.text, "The coach has not written a read of Sam yet.")
        XCTAssertEqual(waits?.settings, true)
        page.read = PersonBrief(headline: "h", sections: [], calls: 6, updated: now)
        XCTAssertNil(PersonPageWords.readLine(page, waitsInSettings: true), "a read is there")
    }

    func testWhatTheCoverHides() throws {
        var page = PersonPageData(person: "id-sam", name: "Sam Carter", first: "Sam", showsRead: true)
        page.pulse = pulse([Int](repeating: 1, count: 26))
        page.talk = PersonPageData.Talk(share: PersonPageData.Two(you: 0.3, them: 0.6))
        page.readNeeds = "Mossad needs more calls with Sam for a read: 3 of 5"
        XCTAssertFalse(page.hasCovered, "the pulse, the numbers, and the line about the bar are never covered")
        XCTAssertNil(page.coverLabel)
        // The phrases are the person's own words: on a screen that the person sees, they are covered too.
        var withPhrases = page
        withPhrases.phrases = [SignaturePhrase(text: "net-net", count: 41, meetings: 9, ratio: 8)]
        XCTAssertTrue(withPhrases.hasCovered)
        XCTAssertEqual(withPhrases.coverLabel, "Signature phrases", "the row never names a read that the page does not have")
        var withDials = page
        withDials.dials = [dial(person: 0.2, owner: nil, leans: .left)]
        XCTAssertTrue(withDials.hasCovered)
        XCTAssertEqual(withDials.coverLabel, "The coach’s read")
        var withRead = withPhrases
        withRead.read = PersonBrief(headline: "h", sections: [], calls: 6, updated: now)
        XCTAssertTrue(withRead.hasCovered)
        XCTAssertEqual(withRead.coverLabel, "The coach’s read")
        let world = try PersonPageWorld(root: tempDirectory())
        let sam = try XCTUnwrap(world.tools().personPage("id-sam", calendar: calendar))
        var smallTalkOnly = page
        smallTalkOnly.smallTalk = sam.smallTalk
        XCTAssertTrue(smallTalkOnly.hasCovered)
        XCTAssertEqual(smallTalkOnly.coverLabel, "The coach’s read")
        XCTAssertTrue(sam.hasCovered)
    }
}
