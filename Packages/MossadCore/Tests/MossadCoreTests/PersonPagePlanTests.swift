import XCTest
@testable import MossadCore

/// When the person page's data and the phrases of all people are made again.
final class PersonPagePlanTests: XCTestCase {
    private typealias Stamp = PersonPhraseCount.Stamp

    // MARK: The phrases of all people

    func testTheFirstCountStartsAndTheSameStampNeverCountsTwice() {
        var plan = PersonPhraseCount()
        let stamp = Stamp(records: 4, people: 9)
        XCTAssertTrue(plan.start(stamp, recording: false))
        XCTAssertFalse(plan.start(stamp, recording: false), "one count at a time")
        XCTAssertEqual(plan.generation, 0)
        plan.finish()
        XCTAssertEqual(plan.generation, 1)
        XCTAssertEqual(plan.counted, stamp)
        XCTAssertFalse(plan.start(stamp, recording: false), "once per change of the records or the people")
    }

    func testNoCountStartsWhileACallRecords() {
        var plan = PersonPhraseCount()
        let stamp = Stamp(records: 4, people: 9)
        XCTAssertFalse(plan.start(stamp, recording: true))
        XCTAssertNil(plan.running)
        XCTAssertTrue(plan.start(stamp, recording: false), "it starts when the call ended")
    }

    func testAChangeOfTheRecordsOrThePeopleCountsAgain() {
        var plan = PersonPhraseCount()
        XCTAssertTrue(plan.start(Stamp(records: 4, people: 9), recording: false))
        plan.finish()
        XCTAssertTrue(plan.start(Stamp(records: 5, people: 9), recording: false))
        plan.finish()
        XCTAssertTrue(plan.start(Stamp(records: 5, people: 10), recording: false))
        plan.finish()
        XCTAssertEqual(plan.generation, 3)
    }

    func testAChangeDuringACountWaitsForItsEndAndThenCounts() {
        var plan = PersonPhraseCount()
        let old = Stamp(records: 4, people: 9), new = Stamp(records: 5, people: 9)
        XCTAssertTrue(plan.start(old, recording: false))
        XCTAssertFalse(plan.start(new, recording: false))
        plan.finish()
        XCTAssertEqual(plan.counted, old, "the count that ended was of the older records")
        XCTAssertTrue(plan.start(new, recording: false))
    }

    func testAFinishWithNoCountChangesNothing() {
        var plan = PersonPhraseCount()
        plan.finish()
        XCTAssertEqual(plan, PersonPhraseCount())
    }

    // MARK: The page of one person

    private func inputs(_ name: String = "Sam Carter") -> PersonPageInputs {
        PersonPageInputs(person: "id-sam", name: name, records: 1, people: 2, coach: 3, reads: true, smallTalk: true, phrases: 0, edits: 0)
    }

    func testThePageIsMadeAgainOnlyWhenAnInputChanges() {
        let before = inputs()
        XCTAssertEqual(before, inputs())
        var changes: [PersonPageInputs] = []
        for change in 0..<8 {
            var next = inputs()
            switch change {
            case 0: next.person = "id-ana"
            case 1: next.records += 1
            case 2: next.people += 1
            case 3: next.coach += 1
            case 4: next.reads = false
            case 5: next.smallTalk = false
            case 6: next.phrases += 1
            default: next.edits += 1
            }
            changes.append(next)
        }
        XCTAssertTrue(changes.allSatisfy { $0 != before })
        XCTAssertEqual(Set(changes).count, 8)
    }

    func testThePageOfBeforeStaysOnlyForTheSamePerson() {
        let sam = PersonPageData(person: "id-sam", name: "Sam Carter", first: "Sam")
        XCTAssertTrue(inputs().keeps(sam))
        XCTAssertFalse(inputs("Ana Ruiz").keeps(sam), "another person's page never shows under this name")
        XCTAssertFalse(inputs().keeps(nil))
        var other = inputs()
        other.person = "id-other"
        XCTAssertFalse(other.keeps(sam), "the same name under another id is another person")
    }

    // MARK: The phrases of all people, from the tools

    func testOneCountGivesEachPersonThePhrasesThatThePageCountsAlone() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        let tools = world.tools()
        let all = tools.signaturePhrases()
        let alone = try XCTUnwrap(tools.personPage("id-sam", calendar: PersonPageWorld.calendar))
        XCTAssertEqual(all["id-sam"], alone.phrases)
        XCTAssertFalse(alone.phrases.isEmpty)
        XCTAssertNil(all["id-owner"], "the owner has none")
        XCTAssertNil(all["id-dana"], "a person who keeps no read has none")
        let kept = try XCTUnwrap(tools.personPage("id-sam", phrases: all["id-sam"] ?? [], calendar: PersonPageWorld.calendar))
        XCTAssertEqual(kept, alone, "the page made from the kept count is the page made alone")
    }

    // MARK: The preview's scroll hook

    func testTheScrollHookKnowsThePartsByTheirNames() {
        XCTAssertEqual(PersonPagePart.allCases.map(\.rawValue), ["read", "style", "pairs", "smalltalk", "phrases", "pulse", "numbers"])
        XCTAssertEqual(PersonPagePart(hook: "pulse"), .pulse)
        XCTAssertEqual(PersonPagePart(hook: " SmallTalk "), .smallTalk)
        XCTAssertNil(PersonPagePart(hook: "archetype"), "the first part needs no scroll")
        XCTAssertNil(PersonPagePart(hook: ""))
    }
}
