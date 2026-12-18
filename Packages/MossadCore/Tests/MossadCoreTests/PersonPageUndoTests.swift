import XCTest
@testable import MossadCore

/// "Not right" on the person page waits 6 seconds before anything is saved: the part is hidden, one line offers
/// Undo, and only a wait that ran out reaches the store.
final class PersonPageUndoTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testOnlyNotRightWaits() {
        XCTAssertTrue(PersonPageUndo.waits(.notRight(point: "r1")))
        XCTAssertTrue(PersonPageUndo.waits(.archetypeRefused))
        XCTAssertFalse(PersonPageUndo.waits(.archetypeRenamed("The Keeper")))
        XCTAssertFalse(PersonPageUndo.waits(.askedAbout("f1")))
        XCTAssertFalse(PersonPageUndo.waits(.deletedFact("f1")))
        var undo = PersonPageUndo()
        XCTAssertFalse(undo.mark(.deletedFact("f1"), at: t0), "the caller saves it at once")
        XCTAssertTrue(undo.isEmpty)
    }

    func testNothingIsDueBeforeSixSecondsAndTheEditIsDueOnce() {
        var undo = PersonPageUndo()
        XCTAssertTrue(undo.mark(.notRight(point: "r1"), at: t0))
        XCTAssertTrue(undo.holds(.notRight(point: "r1")))
        XCTAssertEqual(undo.next, at(6))
        XCTAssertEqual(undo.due(at: at(5.9)), [])
        XCTAssertTrue(undo.holds(.notRight(point: "r1")))
        XCTAssertEqual(undo.due(at: at(6)), [.notRight(point: "r1")])
        XCTAssertTrue(undo.isEmpty)
        XCTAssertNil(undo.next)
        XCTAssertEqual(undo.due(at: at(60)), [], "never saved twice")
    }

    func testUndoTakesTheEditBackAndNothingIsEverDue() {
        var undo = PersonPageUndo()
        undo.mark(.archetypeRefused, at: t0)
        XCTAssertTrue(undo.undo(.archetypeRefused))
        XCTAssertTrue(undo.isEmpty)
        XCTAssertEqual(undo.due(at: at(60)), [])
        XCTAssertFalse(undo.undo(.archetypeRefused), "nothing waits")
    }

    func testEachEditHasItsOwnSixSeconds() {
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: "r1"), at: t0)
        undo.mark(.notRight(point: "r2"), at: at(4))
        XCTAssertEqual(undo.next, at(6))
        XCTAssertEqual(undo.due(at: at(7)), [.notRight(point: "r1")])
        XCTAssertEqual(undo.next, at(10))
        XCTAssertTrue(undo.undo(.notRight(point: "r2")))
        XCTAssertEqual(undo.due(at: at(11)), [])
    }

    func testASecondClickOnTheSameThingKeepsTheFirstTime() {
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: "r1"), at: t0)
        XCTAssertTrue(undo.mark(.notRight(point: "r1"), at: at(3)))
        XCTAssertEqual(undo.next, at(6))
        XCTAssertEqual(undo.due(at: at(6)).count, 1)
    }

    func testTheEditsThatAreDueComeInTheOrderOfTheClicks() {
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: "r2"), at: t0)
        undo.mark(.archetypeRefused, at: at(1))
        undo.mark(.notRight(point: "r1"), at: at(2))
        XCTAssertEqual(undo.due(at: at(30)), [.notRight(point: "r2"), .archetypeRefused, .notRight(point: "r1")])
    }

    func testThePageClosedGivesEachEditThatWaitsToSaveOnce() {
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: "r2"), at: t0)
        undo.mark(.archetypeRefused, at: at(1))
        undo.mark(.notRight(point: "r1"), at: at(2))
        undo.undo(.notRight(point: "r2"))
        // Another person, a rename, the window's close: the click was made, so it is saved, whatever is left of the wait.
        XCTAssertEqual(undo.closed(), [.archetypeRefused, .notRight(point: "r1")], "in the order of the clicks, and never one that Undo took back")
        XCTAssertTrue(undo.isEmpty)
        XCTAssertNil(undo.next)
        XCTAssertEqual(undo.closed(), [], "never saved twice")
        XCTAssertEqual(undo.due(at: at(60)), [])
    }

    func testAPageThatClosesAfterTheWaitSavesNothingTwice() {
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: "r1"), at: t0)
        undo.mark(.notRight(point: "r2"), at: at(5))
        XCTAssertEqual(undo.due(at: at(7)), [.notRight(point: "r1")])
        XCTAssertEqual(undo.closed(), [.notRight(point: "r2")])
        var none = PersonPageUndo()
        XCTAssertEqual(none.closed(), [])
    }

    // MARK: What the page hides meanwhile

    func testAMarkedPointShowsTheLineAndTheAdviceThatRestsOnItIsHidden() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        let read = world.samRead
        let insight = read.sections[0].points[0], advice = read.sections[2].points[0], other = read.sections[0].points[1]
        var undo = PersonPageUndo()
        XCTAssertEqual(undo.state(of: insight, in: read), .shown)
        undo.mark(.notRight(point: PersonPageData.id(of: insight)), at: t0)
        XCTAssertEqual(undo.state(of: insight, in: read), .marked)
        XCTAssertEqual(undo.state(of: advice, in: read), .hidden, "it goes with the insight, so it does not stay for 6 seconds alone")
        XCTAssertEqual(undo.state(of: other, in: read), .shown)
        XCTAssertFalse(undo.headlineMarked(in: read))
        undo.undo(.notRight(point: PersonPageData.id(of: insight)))
        XCTAssertEqual(undo.state(of: advice, in: read), .shown)
    }

    func testAMarkedHeadlineIsOnlyTheHeadline() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        let read = world.samRead
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: PersonBrief.Point.id(of: read.headline)), at: t0)
        XCTAssertTrue(undo.headlineMarked(in: read))
        XCTAssertTrue(read.sections.flatMap(\.points).allSatisfy { undo.state(of: $0, in: read) == .shown },
                      "the next insight takes the headline's place only when the wait ran out")
    }

    func testTheArchetypeIsMarked() {
        var undo = PersonPageUndo()
        XCTAssertFalse(undo.archetypeMarked)
        undo.mark(.archetypeRefused, at: t0)
        XCTAssertTrue(undo.archetypeMarked)
    }

    func testTheSavedPageIsThePageAfterTheWait() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        let page = try XCTUnwrap(world.tools().personPage("id-sam", calendar: PersonPageWorld.calendar))
        let read = try XCTUnwrap(page.read)
        let insight = read.sections[0].points[0]
        var undo = PersonPageUndo()
        undo.mark(.notRight(point: PersonPageData.id(of: insight)), at: t0)
        var shown = page
        for edit in undo.due(at: at(6)) { shown = shown.applying(edit, now: at(6)) }
        XCTAssertFalse(try XCTUnwrap(shown.read).sections.flatMap(\.points).contains { $0.text == insight.text })
    }
}
