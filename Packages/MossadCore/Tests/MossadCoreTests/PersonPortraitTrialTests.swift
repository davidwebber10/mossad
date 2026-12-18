#if DEBUG
import XCTest
@testable import MossadCore

/// The trial of the portrait on saved reads: what it prints, that it saves nothing, and when it sends nothing.
final class PersonPortraitTrialTests: XCTestCase {
    private var world: PersonPageWorld!
    private var paths: Paths { world.paths }
    private var usage: URL { paths.root.deletingLastPathComponent().appendingPathComponent("trial-usage-\(paths.root.lastPathComponent)") }
    private static let model = "claude-fable-5-2"

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
        for r in world.records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(world.people)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: usage) }

    /// Every file under the profile's folder with its size and date, to prove that a trial changes none.
    private func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        let e = FileManager.default.enumerator(at: paths.root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        while let url = e?.nextObject() as? URL {
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            out[url.path] = "\(v.fileSize ?? 0)|\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return out
    }

    private func command(_ args: [String], model: PortraitStubModel?, live: @escaping @Sendable () -> Bool = { false }) async -> (status: Int32, text: String) {
        final class Lines: @unchecked Sendable { var all: [String] = [] }
        let lines = Lines()
        let status = await PersonReadTrial.command(["Mossad", "--read-trial"] + args, paths: paths, owner: PersonPageWorld.owner, plan: (Self.model, .claude),
                                                   makeModel: { log in model?.log = log; return model }, isLive: live, usageFolder: usage, now: { PersonPageWorld.now },
                                                   say: { lines.all.append($0) })
        return (status, lines.all.joined(separator: "\n"))
    }

    func testThePortraitOfOnePersonIsPrintedWithItsSizeItsCostTheAnswerAndWhatTheChecksKeep() async throws {
        let before = snapshot()
        let stub = PortraitStubModel([PersonPortraitWriterTests.good.merging(["superpower_from": "R77"]) { _, new in new }])
        stub.tokens = (input: 2_000, output: 500, model: Self.model)
        let out = await command(["--portrait", "sam carter"], model: stub)
        XCTAssertEqual(out.status, 0, out.text)
        XCTAssertEqual(stub.users.count, 1)
        XCTAssertTrue(stub.users[0].hasPrefix("P1's first name: Sam\n"))
        XCTAssertTrue(out.text.contains("Model claude-fable-5-2. Portraits to write: 1. One request each, one after the other."), out.text)
        XCTAssertTrue(out.text.contains("Estimated cost: $"), out.text)
        XCTAssertTrue(out.text.contains("SAM CARTER   a read from 30 calls, 10 points"), out.text)
        XCTAssertTrue(out.text.contains("Request: \(PersonPortraitWriter.system.count + stub.users[0].count) characters."), out.text)
        XCTAssertTrue(out.text.contains("The archetype of now: The Auditor (from the counted habits)."), out.text)
        let one = Pricing.cost(UsageEvent(date: PersonPageWorld.now, callID: nil, service: .claude, purpose: .coach, model: Self.model, inputTokens: 2_000, outputTokens: 500))
        XCTAssertTrue(out.text.contains("Tokens: 2000 in, 500 out. Cost: " + String(format: "$%.2f", one) + "."), out.text)
        XCTAssertTrue(out.text.contains("THE ANSWER\n{"), out.text)
        XCTAssertTrue(out.text.contains("\"superpower_from\" : \"R77\""), "the answer as the model gave it")
        XCTAssertTrue(out.text.contains("AFTER THE CHECKS\nThe Baseline Keeper   [ruler]\nSam wants to know what a number was measured against before she trusts it."), out.text)
        XCTAssertTrue(out.text.contains("Superpower: Sam finds the missing baseline before a plan costs money.   (0 moments)"), out.text)
        XCTAssertTrue(out.text.contains("Chips: Asks for the baseline ("), out.text)
        XCTAssertTrue(out.text.contains("  order: left (Answer first | Path first), 1 moment"), out.text)
        XCTAssertTrue(out.text.contains("  objection: not known"), out.text)
        XCTAssertTrue(out.text.contains("1 with no point of the read, 0 chips out by the word check. Requests: 1."), out.text)
        XCTAssertTrue(out.text.hasSuffix("Nothing was saved."))
        XCTAssertEqual(snapshot(), before, "the trial writes nothing in the profile")
        XCTAssertFalse(FileManager.default.fileExists(atPath: usage.path), "its own usage rows are removed at the end")
    }

    func testTheOwnersDialsArePrintedAndNothingIsSaved() async throws {
        let before = snapshot()
        let stub = PortraitStubModel([])
        let out = await command(["--owner-portrait"], model: stub)
        XCTAssertEqual(out.status, 0, out.text)
        XCTAssertEqual(stub.users.count, 1)
        XCTAssertFalse(stub.users[0].contains("P1"))
        XCTAssertTrue(out.text.contains("Portraits to write: 0, and the owner's dials."), out.text)
        XCTAssertTrue(out.text.contains("THE OWNER'S DIALS   "), out.text)
        XCTAssertTrue(out.text.contains("\"place\" : \"leansRight\""), out.text)
        XCTAssertTrue(out.text.contains("  order: leansRight (Answer first | Path first), 2 moments"), out.text)
        XCTAssertTrue(out.text.contains("1 dial dropped: not lines of the owner from 2 calls."), out.text)
        XCTAssertTrue(out.text.contains("Tokens: not known"), out.text)
        XCTAssertEqual(snapshot(), before)
    }

    func testEstimateOnlySendsNothing() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await command(["--portrait", "--all", "--owner-portrait", "--estimate-only"], model: stub)
        XCTAssertEqual(out.status, 0)
        XCTAssertTrue(stub.users.isEmpty)
        XCTAssertTrue(out.text.contains("Portraits to write: 1, and the owner's dials."), out.text)
        XCTAssertTrue(out.text.hasSuffix("Nothing was sent."))
    }

    func testAPersonWithNoReadThatShowsAndANameThatFitsNobodyGetNoRequest() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        var out = await command(["--portrait", "--people", "Lou Park, Nobody Here, Dana Lee, id-sam", "--limit", "1"], model: stub)
        XCTAssertTrue(out.text.contains("Lou Park: no read that shows is saved, so there is nothing to make a portrait from."), out.text)
        XCTAssertTrue(out.text.contains("Nobody Here: no saved person has that name or id."), out.text)
        XCTAssertTrue(out.text.contains("Dana Lee: no read that shows is saved"), "a person who keeps no read")
        XCTAssertEqual(stub.users.count, 1, "Sam, by the id")
        out = await command(["--portrait", "Lee Park"], model: stub)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("Lee Park: two saved people have that name: give the id."), out.text)
        XCTAssertTrue(out.text.hasSuffix("Nothing was sent."))
        out = await command(["--portrait"], model: stub)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("--owner-portrait"), "the usage")
        XCTAssertEqual(stub.users.count, 1)
    }

    func testACallThatRecordsStopsTheTrialBeforeARequest() async throws {
        let stub = PortraitStubModel([PersonPortraitWriterTests.good])
        let out = await command(["--portrait", "Sam Carter", "--owner-portrait"], model: stub, live: { true })
        XCTAssertEqual(out.status, 3)
        XCTAssertTrue(stub.users.isEmpty)
        XCTAssertTrue(out.text.contains("A call records now."), out.text)
    }

    func testNoKeySendsNothing() async throws {
        let out = await command(["--portrait", "Sam Carter"], model: nil)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("has no key. Nothing was sent."), out.text)
    }
}
#endif
