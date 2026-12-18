#if DEBUG
import XCTest
@testable import MossadCore

/// The trial of the read on real calls: what it prints, that it saves nothing, and when it stops.
final class PersonReadTrialTests: XCTestCase {
    private let now = ReadFixture.now
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private var usage: URL { root.appendingPathComponent("trial-usage") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("trial-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ f: ReadFixture, profile: CoachProfile = CoachProfile()) throws {
        try paths.ensureDirectories()
        for r in f.records {
            try FileManager.default.createDirectory(at: paths.callDirectory(r.id), withIntermediateDirectories: true)
            try r.save(to: paths.callDirectory(r.id))
        }
        try PeopleStore(directory: paths.people).replaceAll(f.people)
        let store = PersonaStore(paths: paths)
        for p in f.personas.values { try store.save(p) }
        f.ledger.save(to: store.directory)
        try profile.save(to: paths.coach)
    }

    /// Every file under the profile's folder with its size and date, to prove that a trial changes none.
    private func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        let e = FileManager.default.enumerator(at: paths.root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        while let url = e?.nextObject() as? URL {
            guard !url.path.hasPrefix(usage.path), let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            out[url.path] = "\(v.fileSize ?? 0)|\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return out
    }

    private func command(_ args: [String], model: ReadStubModel?, live: @escaping @Sendable () -> Bool = { false }) async -> (status: Int32, text: String) {
        final class Lines: @unchecked Sendable { var all: [String] = [] }
        let lines = Lines()
        let status = await PersonReadTrial.command(["Mossad"] + args, paths: paths, owner: ReadFixture.owner, plan: (Self.model, .claude),
                                                   makeModel: { log in model?.log = log; return model }, isLive: live, usageFolder: usage, now: { ReadFixture.now },
                                                   say: { lines.all.append($0) })
        return (status, lines.all.joined(separator: "\n"))
    }

    private static let model = "claude-sonnet-5-5"

    func testTheSizesAreTheTokensOfTheTrialsOwnRequestsAndTheirPrice() async throws {
        let (f, profile) = fixture()
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.tokens = (input: 20_000, output: 3_000, model: Self.model)
        let out = await command(["--read-trial", "Sam Carter"], model: model)
        let one = Pricing.cost(UsageEvent(date: now, callID: nil, service: .claude, purpose: .coach, model: Self.model, inputTokens: 20_000, outputTokens: 3_000))
        XCTAssertGreaterThan(one, 0)
        XCTAssertTrue(out.text.contains("Tokens: 20000 in, 3000 out. Cost: " + String(format: "$%.2f", one) + "."), out.text)
        XCTAssertTrue(out.text.contains("TOTAL: 1 person, 1 request, 20000 tokens in, 3000 tokens out, " + String(format: "$%.2f", one)), out.text)
        XCTAssertTrue(out.text.hasPrefix("Model claude-sonnet-5-5. People to read: 1. One request for a person, one after the other."), out.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.usage.appendingPathComponent(UsageLog.fileName).path), "no row in the profile's usage log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: usage.path))
    }

    private func fixture() -> (ReadFixture, CoachProfile) {
        var f = ReadFixture.samOverTheBar()
        for i in 0..<3 { f.usual("a\(i)", daysAgo: Double(i + 1), with: "Ana Ruiz") }
        var profile = CoachProfile()
        profile.people["Sam Carter"] = CoachPerson(note: "", calls: 6, lastSeen: now)
        profile.people["Sam Carter"]!.person = f.samID
        profile.people["Sam Carter"]!.brief = PersonBrief(headline: "Bring a clear recommendation.", sections: [
            PersonBrief.Section(title: "How to engage them", points: [PersonBrief.Point(text: "Test it with ops early.", callID: "s1")]),
        ], calls: 6, updated: now, style: 2)
        return (f, profile)
    }

    func testOnePersonPrintsTheReadOfNowTheNewReadTheDroppedPointsAndTheSizes() async throws {
        let (f, profile) = fixture()
        try write(f, profile: profile)
        let before = snapshot()
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        let out = await command(["--read-trial", "Sam Carter"], model: model)
        XCTAssertEqual(out.status, 0, out.text)
        let text = out.text
        let order = ["SAM CARTER", "6 calls on 6 days, 40 minutes of talk", "THE READ OF NOW", "Bring a clear recommendation.", "- Test it with ops early.",
                     "THE NEW READ", "Sam decides only after Sam has seen the earlier case.", "How Sam thinks", "- A short yes from Sam means Sam is listening",
                     "How to engage them", "Try: Ask Sam: how would you put it?", "What they expect", "Seen in 2 of 6 calls.", "DROPPED", "[W1] Sam says yes and then waits.",
                     "code: lines of this person from 1 call, not 2", "1 cited id was no line of this person in the pack, and came off its point.", "SIZES",
                     "Pack: 6 of 6 calls with lines of this person fit (0 older left out), ", " characters of conversations, 12 lines with an id. Habits in the index: 1.",
                     "Characters: ", " to the writer. Requests: 1.", "TOTAL: 1 person, 1 request,"]
        var from = text.startIndex
        for part in order {
            guard let r = text.range(of: part, range: from..<text.endIndex) else { return XCTFail("missing or out of order: \(part)\n\(text)") }
            from = r.upperBound
        }
        // A proof is the day and the person's own words, from the record.
        XCTAssertTrue(text.contains("\"Yep.\""), text)
        XCTAssertTrue(text.contains(PersonReadEvidence.dayText(PersonReadEvidence.Context.day(f.records[0].start)) + "  \"I would rather see what it did last time"))
        XCTAssertTrue(text.contains("Seen in 3 of 6 calls."))
        XCTAssertFalse(text.lowercased().contains("judge"))
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertEqual(snapshot(), before, "the trial saves nothing in the profile")
        XCTAssertEqual(CoachProfile.peek(in: paths.coach), profile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: usage.path), "its own usage folder is removed")
    }

    func testAllRunsEachPersonOverTheBarAndNamesTheOthersInOneLine() async throws {
        var (f, profile) = fixture()
        for i in 0..<7 { f.keep(f.usual("l\(i)", daysAgo: Double(10 + i * 7), with: "Lee Park", title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: f.lee) }
        profile.people["Lee Park"] = nil
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await command(["--read-trial", "--all"], model: model)
        XCTAssertEqual(out.status, 0, out.text)
        let lee = try XCTUnwrap(out.text.range(of: "LEE PARK")), sam = try XCTUnwrap(out.text.range(of: "SAM CARTER"))
        XCTAssertLessThan(lee.lowerBound, sam.lowerBound, "the person with the most calls first")
        XCTAssertTrue(out.text.contains("No read is saved."), "Lee has none")
        XCTAssertTrue(out.text.contains("Ana Ruiz: Mossad needs more calls with Ana for a read: 3 of 5"))
        XCTAssertFalse(out.text.contains("ANA RUIZ"))
        XCTAssertEqual(model.requests.count, 2)
        XCTAssertTrue(out.text.contains("TOTAL: 2 people, 2 requests"))
        XCTAssertTrue(out.text.contains("1 person under the bar"))
        out = await command(["--read-trial", "--all", "--limit", "1"], model: model)
        XCTAssertEqual(model.requests.count, 3)
        XCTAssertFalse(out.text.contains("SAM CARTER"))
        XCTAssertTrue(out.text.contains("TOTAL: 1 person, 1 request,"))
    }

    func testAPersonWhoseReplyIsCutOffTwiceStillCountsInTheTotal() async throws {
        let (f, profile) = fixture()
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        model.tokens = (input: 20_000, output: 3_000, model: Self.model)
        model.cutOffAt = [1, 2]
        let out = await command(["--read-trial", "Sam Carter"], model: model)
        let one = Pricing.cost(UsageEvent(date: now, callID: nil, service: .claude, purpose: .coach, model: Self.model, inputTokens: 20_000, outputTokens: 3_000))
        XCTAssertTrue(out.text.contains("No read: Claude's reply was cut off at the output limit"), out.text)
        XCTAssertTrue(out.text.contains("Requests: 2. Tokens: 40000 in, 6000 out. Cost: " + String(format: "$%.2f", one * 2) + "."), out.text)
        XCTAssertTrue(out.text.contains("TOTAL: 1 person, 2 requests, 40000 tokens in, 6000 tokens out, " + String(format: "$%.2f", one * 2)), out.text)
        XCTAssertEqual(model.requests.count, 2)
    }

    func testAListOfPeopleRunsThosePeopleInItsOrder() async throws {
        var (f, profile) = fixture()
        for i in 0..<7 { f.keep(f.usual("l\(i)", daysAgo: Double(10 + i * 7), with: "Lee Park", title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: f.lee) }
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await command(["--read-trial", "--people", " sam carter, Nobody Here ,Ana Ruiz,\(f.lee.id.rawValue),Sam Carter"], model: model)
        XCTAssertEqual(out.status, 0, out.text)
        let sam = try XCTUnwrap(out.text.range(of: "SAM CARTER")), lee = try XCTUnwrap(out.text.range(of: "LEE PARK"))
        XCTAssertLessThan(sam.lowerBound, lee.lowerBound, "in the order of the list, not by calls")
        XCTAssertTrue(out.text.contains("Nobody Here: no saved person has that name or id."))
        XCTAssertTrue(out.text.contains("Ana Ruiz: Mossad needs more calls with Ana for a read: 3 of 5"))
        XCTAssertEqual(model.requests.count, 2, "a person named twice is read once")
        XCTAssertTrue(out.text.contains("People to read: 2."))
        XCTAssertTrue(out.text.contains("TOTAL: 2 people, 2 requests"))
        out = await command(["--read-trial", "--people", "Nobody Here"], model: model)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.hasSuffix("Nothing was sent."))
        out = await command(["--read-trial", "--people"], model: model)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("--people \"<a>,<b>\""))
        XCTAssertEqual(model.requests.count, 2)
    }

    func testTheTrialsModelIsTheFlagElseThePeopleModel() {
        let people = ModelJob.people.selection(provider: .anthropic, choices: ModelChoices(notes: "claude-sonnet-5-5"))
        XCTAssertEqual(PersonReadTrial.model(["--read-trial", "--all"], people: people), "latest:fable", "the default of People on Anthropic")
        XCTAssertEqual(PersonReadTrial.model(["--read-trial", "--all"], people: "claude-opus-5-5"), "claude-opus-5-5", "the owner's People model")
        XCTAssertEqual(PersonReadTrial.model(["--read-trial", "--all", "--model", "latest:opus"], people: people), "latest:opus")
        XCTAssertEqual(PersonReadTrial.model(["--read-trial", "--model", "gpt-6-sol", "Sam Carter"], people: "gpt-6-luna"), "gpt-6-sol")
        XCTAssertEqual(PersonReadTrial.model(["--read-trial", "--all", "--model"], people: "llama"), "llama", "a flag with no value changes nothing")
        XCTAssertEqual(PersonReadWriter.plan(provider: .anthropic, chosen: "latest:fable")?.name.hasPrefix("claude-fable"), true)
    }

    func testItStopsWhenACallRecordsAndSendsNothingMore() async throws {
        var (f, profile) = fixture()
        for i in 0..<7 { f.keep(f.usual("l\(i)", daysAgo: Double(10 + i * 7), with: "Lee Park", title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync"), of: f.lee) }
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await command(["--read-trial", "--all"], model: model, live: { true })
        XCTAssertEqual(out.status, 3)
        XCTAssertTrue(model.requests.isEmpty)
        XCTAssertTrue(out.text.contains("A call records now."), out.text)
        // A call that starts after the first person: the second is not sent.
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        out = await command(["--read-trial", "--all"], model: model, live: { count.n += 1; return count.n > 1 })
        XCTAssertEqual(out.status, 3)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertTrue(out.text.contains("LEE PARK"))
        XCTAssertFalse(out.text.contains("SAM CARTER"))
        XCTAssertTrue(out.text.contains("TOTAL: 1 person, 1 request,"))
    }

    func testAPersonUnderTheBarOrNotFoundGetsNoRequest() async throws {
        let (f, profile) = fixture()
        try write(f, profile: profile)
        let model = ReadStubModel(writer: PersonReadWriterTests.draft())
        var out = await command(["--read-trial", "Ana Ruiz"], model: model)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("Mossad needs more calls with Ana for a read: 3 of 5"))
        out = await command(["--read-trial", "Nobody Here"], model: model)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("Nobody Here: no saved person has that name or id.\nNothing was sent."), out.text)
        out = await command(["--read-trial", f.samID, "--estimate-only"], model: model)
        XCTAssertEqual(out.status, 0)
        XCTAssertTrue(out.text.contains("Nothing was sent."))
        out = await command(["--read-trial"], model: model)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(model.requests.isEmpty)
        out = await command(["--read-trial", "sam carter"], model: nil)
        XCTAssertEqual(out.status, 1)
        XCTAssertTrue(out.text.contains("has no key"))
    }

    func testTheLastCallLineOfTheLogSaysWhetherACallRecords() {
        let log = """
        2026-12-17T20:00:00Z INFO Call started: Zoom
        2026-12-17T20:30:00Z INFO Something else
        2026-12-17T20:35:51Z INFO Call ended
        2026-12-17T20:36:00Z INFO Person read: 7 points written
        """
        XCTAssertEqual(PersonReadTrial.callInLog(log), false)
        XCTAssertEqual(PersonReadTrial.callInLog(log + "\n2026-12-17T21:00:00Z INFO Call started: Meet\n2026-12-17T21:00:02Z INFO x"), true)
        XCTAssertNil(PersonReadTrial.callInLog("2026-12-17T20:36:00Z INFO Launched"))
        let me = ForegroundState(pid: ProcessInfo.processInfo.processIdentifier, started: nil, recording: true)
        XCTAssertTrue(PersonReadTrial.callIsLive(foreground: .state(me), log: log), "the app in front says that a call records")
        XCTAssertFalse(PersonReadTrial.callIsLive(foreground: .state(ForegroundState(pid: me.pid, started: nil, recording: false)), log: log))
        XCTAssertFalse(PersonReadTrial.callIsLive(foreground: .state(ForegroundState(pid: 999_999, started: nil, recording: true)), log: log), "that app is gone")
        XCTAssertTrue(PersonReadTrial.callIsLive(foreground: .unreadable, log: log), "as a worker reads it")
        XCTAssertFalse(PersonReadTrial.callIsLive(foreground: .missing, log: log))
        XCTAssertTrue(PersonReadTrial.callIsLive(foreground: .missing, log: "2026-12-17T21:00:00Z INFO Call started: Meet"))
        XCTAssertFalse(PersonReadTrial.callIsLive(foreground: .missing, log: nil))
    }

    func testTheTrialIsACommandAndNeverAPreview() {
        XCTAssertTrue(AppIdentity.commands.contains("--read-trial"))
        XCTAssertFalse(AppIdentity(bundleID: AppIdentity.mainBundleID, arguments: ["Mossad", "--ui-preview", "--read-trial", "Sam Carter"], environment: ["MOSSAD_ROOT": "/tmp/x"]).isPreview)
    }
}
#endif
