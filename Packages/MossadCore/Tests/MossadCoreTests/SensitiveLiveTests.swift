import XCTest
@testable import MossadCore

final class SensitiveLiveTests: XCTestCase {
    private func turn(_ order: Int, _ text: String, final: Bool = true) -> Data {
        json(["type": "Turn", "turn_order": order, "end_of_turn": final, "transcript": text])
    }

    private func live() -> LiveTranscript {
        var l = LiveTranscript()
        l.hidesNumbers = true
        return l
    }

    func testANumberOverTwoTurnsIsHiddenInBoth() {
        var l = live()
        l.apply(turn(0, "It is 4111 1111"), source: .me, at: 10)
        l.apply(turn(1, "1111 1111."), source: .me, at: 14)
        XCTAssertEqual(l.lines.map(\.text), ["It is [card number]", "[card number]."])
    }

    /// The draft completes the number; the final text of the same turn comes in clear again.
    func testTheFinalTextAfterAHiddenDraftIsHiddenToo() {
        var l = live()
        l.apply(turn(0, "It is 4111 1111"), source: .me, at: 10)
        l.apply(turn(1, "1111 1111", final: false), source: .me, at: 14)
        l.apply(turn(1, "1111 1111 and that is it."), source: .me, at: 16)
        XCTAssertEqual(l.lines.map(\.text), ["It is [card number]", "[card number] and that is it."])
    }

    func testAHiddenLineStaysHiddenLongAfter() {
        var l = live()
        l.apply(turn(0, "4111 1111"), source: .me, at: 10)
        l.apply(turn(1, "1111 1111"), source: .me, at: 14)
        for i in 2..<40 { l.apply(turn(i, "And then we talked about chair \(i)."), source: .me, at: 14 + Double(i) * 10) }
        XCTAssertEqual(l.lines.prefix(2).map(\.text), ["[card number]", "[card number]"])
        XCTAssertEqual(l.lines.last?.text, "And then we talked about chair 39.")
    }

    func testTheSavedFileDoesNotHoldWhatWasHidden() throws {
        var l = live()
        l.apply(turn(0, "4111 1111"), source: .me, at: 10)
        l.apply(turn(1, "1111 1111"), source: .me, at: 14)
        let url = tempDirectory().appendingPathComponent("live.json")
        try l.save(to: url)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("1111"))
        let read = try LiveTranscript.load(from: url)
        XCTAssertEqual(read.lines, l.lines)
    }

    func testOffKeepsTheText() {
        var l = LiveTranscript()
        l.apply(turn(0, "4111 1111 1111 1111"), source: .me, at: 10)
        XCTAssertEqual(l.lines.map(\.text), ["4111 1111 1111 1111"])
    }

    /// Off and on again during a call: the lines keep the text they got in between.
    func testALineThatWentOnWhileItWasOffKeepsItsText() {
        var l = live()
        l.apply(turn(0, "We should", final: false), source: .me, at: 10)
        l.hidesNumbers = false
        l.apply(turn(0, "We should ship on Friday."), source: .me, at: 12)
        l.hidesNumbers = true
        l.apply(turn(1, "Yes."), source: .me, at: 15)
        XCTAssertEqual(l.lines.map(\.text), ["We should ship on Friday.", "Yes."])
    }

    func testAResetKeepsTheChoice() {
        var l = live()
        l.reset()
        XCTAssertTrue(l.hidesNumbers)
    }
}

final class SensitiveSettingsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "sensitive-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testTheFilterIsOnAndAssemblyAIsIsOffUntilTheOwnerChooses() {
        let s = ServiceSettings.read(defaults, fullUserName: "Avery Webb")
        XCTAssertTrue(s.hidesNumbers)
        XCTAssertFalse(s.assemblyAIHides)
        XCTAssertTrue(s.configuration(key: { _ in "k" }, usage: nil).hidesNumbers)
        XCTAssertTrue(ToolSettings.read(defaults).hidesNumbers)
    }

    func testTheChoicesReachThePipelineAndAssemblyAI() throws {
        defaults.set(true, forKey: ServiceSettings.assemblyAIHidesKey)
        var s = ServiceSettings.read(defaults, fullUserName: "Avery Webb")
        XCTAssertTrue(try XCTUnwrap(s.transcriber(key: { _ in "k" }, usage: nil) as? AssemblyAIClient).hidesNumbers)
        // The second switch does nothing without the first.
        defaults.set(false, forKey: ServiceSettings.hidesNumbersKey)
        s = ServiceSettings.read(defaults, fullUserName: "Avery Webb")
        XCTAssertFalse(try XCTUnwrap(s.transcriber(key: { _ in "k" }, usage: nil) as? AssemblyAIClient).hidesNumbers)
        XCTAssertFalse(s.configuration(key: { _ in "k" }, usage: nil).hidesNumbers)
        XCTAssertFalse(ToolSettings.read(defaults).hidesNumbers)
    }

    // MARK: AssemblyAI

    func testTheJobAsksForTheLabelsOfEachKind() throws {
        let body = try JSONSerialization.jsonObject(with: AssemblyAIClient.createBody(audioURL: "u", track: .them, speakers: nil, model: "", hidesNumbers: true)) as! [String: Any]
        XCTAssertEqual(body["redact_pii"] as? Bool, true)
        XCTAssertEqual(body["redact_pii_sub"] as? String, "entity_name")
        XCTAssertEqual(body["redact_pii_policies"] as? [String],
                       ["credit_card_number", "credit_card_expiration", "credit_card_cvv", "us_social_security_number", "password"])
        let off = try JSONSerialization.jsonObject(with: AssemblyAIClient.createBody(audioURL: "u", track: .them, speakers: nil, model: "")) as! [String: Any]
        XCTAssertNil(off["redact_pii"])
    }

    func testAssemblyAIsLabelsBecomeMossads() {
        let raw = AssemblyAIClient.RawUtterance(speaker: "A", start: 0, end: 3000, text: "It is [PASSWORD].", words: [
            .init(text: "It", start: 0, end: 300), .init(text: "is", start: 400, end: 700), .init(text: "[PASSWORD].", start: 1000, end: 3000),
        ])
        let u = AssemblyAIClient.split(raw, track: .me)
        XCTAssertEqual(u.map(\.text), ["It is [password]."])
        XCTAssertEqual(u[0].words?.last?.text, "[password].")
        XCTAssertEqual(SensitiveNumbers.spans(in: u), [(1 - SensitiveNumbers.margin)...(3 + SensitiveNumbers.margin)])
    }

    /// AssemblyAI gives each word of a hidden number the label.
    func testARowOfOneLabelIsOneLabel() {
        let words = (0..<4).map { AssemblyAIClient.RawWord(text: "[CREDIT_CARD_NUMBER]", start: $0 * 500, end: $0 * 500 + 400) }
        let u = AssemblyAIClient.split(.init(speaker: "A", start: 0, end: 1900, text: "", words: words), track: .me)
        XCTAssertEqual(u.map(\.text), ["[card number]"])
        XCTAssertEqual(u[0].words?.count, 1)
        XCTAssertEqual(u[0].words?[0].end, 1.9)
    }

    func testTheCostSaysWhatAssemblyAIsFilterAdds() {
        let plain = UsageEvent(date: Date(), callID: nil, service: .assemblyai, purpose: .transcription, model: "assemblyai-stt-3-7", audioSeconds: 3600)
        var hidden = plain
        hidden.hidesNumbers = true
        XCTAssertEqual(Pricing.cost(hidden) - Pricing.cost(plain), 0.08, accuracy: 0.0001)
        let off = Pricing.hourCost(transcription: .assemblyai, ai: .anthropic, model: "")
        let on = Pricing.hourCost(transcription: .assemblyai, ai: .anthropic, model: "", assemblyAIHides: true)
        XCTAssertEqual(on.total - off.total, 0.16, accuracy: 0.0001)
        let other = Pricing.hourCost(transcription: .deepgram, ai: .anthropic, model: "", assemblyAIHides: true)
        XCTAssertEqual(other.total, Pricing.hourCost(transcription: .deepgram, ai: .anthropic, model: "").total)
    }

    // MARK: The web cache

    /// URLSession kept each provider's answer on disk: a whole transcript, also after its meeting was deleted.
    func testTheWebCacheKeepsNothingAndItsOldFilesGo() throws {
        let before = URLCache.shared
        defer { URLCache.shared = before }
        let folder = tempDirectory()
        for name in ["Cache.db", "Cache.db-wal", "Cache.db-shm", "other.txt"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("fsCachedData"), withIntermediateDirectories: true)
        try Data("a transcript".utf8).write(to: folder.appendingPathComponent("fsCachedData/1"))
        WebCache.turnOff(removing: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["other.txt"])
        XCTAssertEqual(URLCache.shared.diskCapacity, 0)
        XCTAssertEqual(URLCache.shared.memoryCapacity, 0)
    }
}
