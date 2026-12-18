import XCTest
@testable import MossadCore

/// What a person over the bar with no read waits for: the owner's yes in Settings > Coach, or the run.
final class PersonReadRoundTests: XCTestCase {
    private let now = PersonPageWorld.now
    private let over = PersonReadBar(calls: 6, days: 6, talkSeconds: 4000)

    private func approval(daysAgo: Double = 1, model: String = "m1", cap: Double? = 4, people: Int? = nil) -> PersonReadLedger.Approval {
        PersonReadLedger.Approval(date: now.addingTimeInterval(-daysAgo * 86_400), model: model, cap: cap, people: people)
    }

    // MARK: The ledger

    func testBeforeTheYesTheRoundNeedsIt() {
        XCTAssertEqual(PersonReadLedger().round(model: "m1", now: now), .needsYes)
    }

    func testARoundThatIsDoneWrites() {
        var ledger = PersonReadLedger()
        ledger.firstRoundDone = true
        XCTAssertEqual(ledger.round(model: "m1", now: now), .writes)
        XCTAssertEqual(ledger.round(model: nil, now: now), .writes)
    }

    func testAYesThatTheRunCanUseWrites() {
        var ledger = PersonReadLedger()
        ledger.approval = approval()
        ledger.spent = 1.5
        XCTAssertEqual(ledger.round(model: "m1", now: now), .writes)
        XCTAssertEqual(ledger.round(model: nil, now: now), .writes, "a model that is not known is not compared")
        ledger.approval = approval(cap: nil, people: 2)
        XCTAssertEqual(ledger.round(model: "m1", now: now), .writes)
    }

    func testAYesThatTheRunCannotUseNeedsANewOne() {
        var ledger = PersonReadLedger()
        ledger.approval = approval()
        ledger.spent = 4
        XCTAssertEqual(ledger.round(model: "m1", now: now), .needsYes, "the cap is spent")
        ledger.spent = 0
        XCTAssertEqual(ledger.round(model: "m2", now: now), .needsYes, "the yes was for another model")
        ledger.approval = approval(daysAgo: 31)
        XCTAssertEqual(ledger.round(model: "m1", now: now), .needsYes, "a yes holds 30 days")
        ledger.approval = approval(cap: nil, people: 0)
        XCTAssertEqual(ledger.round(model: "m1", now: now), .needsYes, "its count of people is used up")
    }

    // MARK: The words

    func testThePersonOverTheBarWaitsForTheYesOrForTheRun() {
        let waits = PersonReadStatus.of(first: "Sam", bar: over, brief: nil, round: .needsYes)
        XCTAssertEqual(waits, .waitsForYes("Mossad writes this read after your yes in Settings › Coach."))
        XCTAssertEqual(waits.line, "Mossad writes this read after your yes in Settings › Coach.")
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: nil, round: .writes), .reading("The coach is reading your calls with Sam."))
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: nil), .reading("The coach is reading your calls with Sam."),
                       "a ledger that is not known is no reason to send the owner to Settings")
    }

    // MARK: A request that failed

    func testAPersonWhoseRequestFailedWaitsForTheNextTryNotForAYes() {
        var ledger = PersonReadLedger()
        XCTAssertFalse(ledger.triesAgain(person: "id-sam", now: now))
        ledger.people["id-sam"] = PersonReadLedger.Entry(date: now.addingTimeInterval(-3600), calls: 6, result: .failed, failures: 1)
        XCTAssertTrue(ledger.triesAgain(person: "id-sam", now: now))
        XCTAssertFalse(ledger.triesAgain(person: "id-lou", now: now))
        XCTAssertFalse(ledger.triesAgain(person: "id-sam", now: now.addingTimeInterval(20 * 3600)), "the wait is over: the person is due, and the round's line is true again")
        ledger.people["id-sam"]?.failures = PersonReadBacklog.maxFailures
        XCTAssertFalse(ledger.triesAgain(person: "id-sam", now: now), "three in a row wait for more calls, not for a day")
        ledger.people["id-sam"] = PersonReadLedger.Entry(date: now, calls: 6, result: .tooFew)
        XCTAssertFalse(ledger.triesAgain(person: "id-sam", now: now))

        // The yes is used up and the request failed: neither "after your yes" nor "is reading" is true.
        let line = "The coach could not write a read of Sam. It tries again within a day."
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: nil, round: .needsYes, triesAgain: true), .triesAgain(line))
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: nil, round: .writes, triesAgain: true).line, line)
        let read = PersonBrief(headline: "H", sections: [], calls: 6, updated: now)
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: read, round: .needsYes, triesAgain: true), .read(read))
    }

    func testThePageSaysThatTheCoachTriesAgain() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        var ledger = PersonReadLedger()
        ledger.people["id-lou"] = PersonReadLedger.Entry(date: now.addingTimeInterval(-3600), calls: 6, result: .failed, failures: 1)
        ledger.save(to: world.paths.coach)
        let page = try XCTUnwrap(world.tools().personPage("id-lou", calendar: PersonPageWorld.calendar))
        XCTAssertEqual(page.readNeeds, "The coach could not write a read of Lou. It tries again within a day.")
        XCTAssertNil(page.readNeedsYes)
        XCTAssertNil(page.readComing)
        let line = PersonPageWords.readLine(page, waitsInSettings: true)
        XCTAssertEqual(line?.text, "The coach could not write a read of Lou. It tries again within a day.")
        XCTAssertEqual([line?.settings, line?.button], [false, false], "Settings has no button for it")
    }

    func testTheYesIsNoMatterUnderTheBarOrWithARead() {
        let under = PersonReadBar(calls: 3, days: 3, talkSeconds: 4000)
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: under, brief: nil, round: .needsYes).line, "Mossad needs more calls with Sam for a read: 3 of 5")
        let read = PersonBrief(headline: "H", sections: [], calls: 6, updated: now)
        XCTAssertEqual(PersonReadStatus.of(first: "Sam", bar: over, brief: read, round: .needsYes), .read(read))
    }

    // MARK: The page and the tool

    func testThePageAndTheToolSayTheLineOfTheLedger() throws {
        let world = try PersonPageWorld(root: tempDirectory())
        func page() throws -> PersonPageData { try XCTUnwrap(world.tools().personPage("id-lou", calendar: PersonPageWorld.calendar)) }
        // The world's first round is done.
        XCTAssertEqual(try page().readComing, "The coach is reading your calls with Lou.")
        XCTAssertNil(try page().readNeedsYes)

        PersonReadLedger().save(to: world.paths.coach)
        let before = try page()
        XCTAssertEqual(before.readNeedsYes, "Mossad writes this read after your yes in Settings › Coach.")
        XCTAssertNil(before.readComing)
        XCTAssertNil(before.readNeeds)
        let said = world.tools().run("read_person", input: ["person": "id-lou"])
        XCTAssertTrue(said.contains("The coach's read: not yet. Mossad writes this read after your yes in Settings › Coach."), said)

        // A yes for the People model of now counts; one for another model does not.
        let model = try XCTUnwrap(world.tools().peopleModel)
        var ledger = PersonReadLedger()
        ledger.approval = PersonReadLedger.Approval(date: now, model: model, cap: nil, people: 3)
        ledger.save(to: world.paths.coach)
        XCTAssertNil(try page().readNeedsYes)
        XCTAssertEqual(try page().readComing, "The coach is reading your calls with Lou.")
        ledger.approval?.model = "another-model"
        ledger.save(to: world.paths.coach)
        XCTAssertNotNil(try page().readNeedsYes)
    }

    func testTheLineOfTheYesIsAButtonToSettings() {
        var page = PersonPageData(person: "id-sam", name: "Sam Carter", first: "Sam", showsRead: true)
        page.readNeedsYes = "Mossad writes this read after your yes in Settings › Coach."
        let line = PersonPageWords.readLine(page, waitsInSettings: false)
        XCTAssertEqual(line?.text, "Mossad writes this read after your yes in Settings › Coach.")
        XCTAssertEqual(line?.settings, true)
        XCTAssertEqual(line?.button, true)
        page.readNeedsYes = nil
        page.readComing = "The coach is reading your calls with Sam."
        XCTAssertEqual(PersonPageWords.readLine(page, waitsInSettings: false)?.button, false)
        XCTAssertEqual(PersonPageWords.readLine(page, waitsInSettings: true)?.button, false, "the older line has its own button under it")
    }
}
