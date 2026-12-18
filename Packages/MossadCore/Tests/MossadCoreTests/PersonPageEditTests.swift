import XCTest
@testable import MossadCore

/// What the page shows right after a click of the owner, before the files answer: the same rules as the stores.
final class PersonPageEditTests: XCTestCase {
    private var world: PersonPageWorld!

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func apply(_ page: PersonPageData, _ edit: PersonPageEdit) -> PersonPageData { page.applying(edit, now: PersonPageWorld.now) }

    private func sam() throws -> PersonPageData {
        try XCTUnwrap(world.tools().personPage("id-sam", calendar: PersonPageWorld.calendar))
    }

    func testAskedAboutLeavesTheAsksAndStaysInTheList() throws {
        let page = try sam()
        let asked = try XCTUnwrap(page.askAbout.first)
        let after = apply(page, .askedAbout(asked.id))
        XCTAssertEqual(after.askAbout.map(\.id), Array(page.askAbout.map(\.id).dropFirst()))
        XCTAssertEqual(after.smallTalk, page.smallTalk, "the fact itself stays")
    }

    func testADeletedFactLeavesTheListAndTheAsks() throws {
        let page = try sam()
        let gone = try XCTUnwrap(page.askAbout.first)
        let after = apply(page, .deletedFact(gone.id))
        XCTAssertFalse(after.smallTalk.contains { $0.id == gone.id })
        XCTAssertFalse(after.askAbout.contains { $0.id == gone.id })
        XCTAssertEqual(after.smallTalk.count, page.smallTalk.count - 1)
    }

    func testNotRightOnAnInsightTakesItAndTheAdviceThatRestsOnIt() throws {
        let page = try sam()
        let read = try XCTUnwrap(page.read)
        let insight = read.sections[0].points[0], advice = read.sections[2].points[0]
        XCTAssertEqual(advice.restsOn, insight.id)
        let after = apply(page, .notRight(point: PersonPageData.id(of: insight)))
        let left = try XCTUnwrap(after.read)
        XCTAssertFalse(left.sections.flatMap(\.points).contains { $0.id == insight.id || $0.id == advice.id })
        XCTAssertNil(after.detail(of: insight))
        XCTAssertNil(after.detail(of: advice))
        XCTAssertEqual(left.headline, read.headline)
        XCTAssertNotNil(after.headlineDetail)
        // The same rule as the coach's memory.
        var memory = CoachProfile()
        memory.setBrief(read, for: "Sam Carter")
        memory.notRight(point: PersonPageData.id(of: insight), of: "Sam Carter", now: PersonPageWorld.now)
        XCTAssertEqual(left, memory.note(on: "Sam Carter", people: .none)?.value.brief)
    }

    func testNotRightOnTheHeadlineGivesTheNextInsightItsPlace() throws {
        let page = try sam()
        let read = try XCTUnwrap(page.read)
        let next = read.sections[0].points[0]
        let after = apply(page, .notRight(point: PersonBrief.Point.id(of: read.headline)))
        let left = try XCTUnwrap(after.read)
        XCTAssertEqual(left.headline, next.text)
        XCTAssertEqual(after.headlineDetail?.proofs, page.detail(of: next)?.proofs, "the proof goes with the words")
        XCTAssertFalse(left.sections.flatMap(\.points).contains { $0.text == next.text })
    }

    func testNotRightOnTheLastPointLeavesNoRead() throws {
        var page = try sam()
        var read = try XCTUnwrap(page.read)
        let only = read.sections[3].points[0]
        read.headline = ""
        read.headlineMoments = nil
        read.sections = [PersonBrief.Section(title: "What Sam expects", points: [only])]
        page.read = read
        let after = apply(page, .notRight(point: PersonPageData.id(of: only)))
        XCTAssertNil(after.read)
        XCTAssertEqual(after.readPoints, [:])
        XCTAssertNil(after.readNeeds, "the page does not guess the line of a person with no read")
    }

    func testNotRightOnAnUnknownPointChangesNothing() throws {
        let page = try sam()
        XCTAssertEqual(apply(page, .notRight(point: "r0000000000")), page)
    }

    func testARefusedArchetypeGoesWithItsChips() throws {
        let page = try sam()
        XCTAssertNotNil(page.archetype)
        let after = apply(page, .archetypeRefused)
        XCTAssertNil(after.archetype)
        XCTAssertEqual(after.archetypeChips, [])
        XCTAssertNil(after.archetypeCalls)
        XCTAssertEqual(after.dials, page.dials, "the habits stay")
    }

    func testARenamedArchetypeHasTheOwnersNameByTheStoresRule() throws {
        let page = try sam()
        let after = apply(page, .archetypeRenamed("  The Baseline Keeper  "))
        XCTAssertEqual(after.archetype?.name, "The Baseline Keeper")
        XCTAssertEqual(after.archetype?.ownerNamed, true)
        XCTAssertEqual(after.archetype?.line, page.archetype?.line)
        XCTAssertEqual(apply(page, .archetypeRenamed("   ")), page, "an empty name changes nothing")
    }
}
