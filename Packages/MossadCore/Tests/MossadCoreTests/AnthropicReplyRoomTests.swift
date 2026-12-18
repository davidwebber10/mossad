import XCTest
@testable import MossadCore

/// One caller can ask for a longer reply than the usual limit. Anthropic's documentation (the models overview and
/// "Long requests" on the errors page): the current models write up to 128K tokens, and a large `max_tokens` goes
/// with the streaming API.
final class AnthropicReplyRoomTests: XCTestCase {
    struct Out: Decodable, Equatable { let headline: String }

    private let schema = Schema.object(["headline": Schema.string])

    private func sse(_ text: [String], stop: String?, output: Int = 7) -> Data {
        var events = [
            #"{"type":"message_start","message":{"model":"claude-fable-5-2","usage":{"input_tokens":200}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
        ]
        for piece in text {
            let delta = String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "text_delta", "text": piece]), as: UTF8.self)
            events.append(#"{"type":"content_block_delta","index":1,"delta":\#(delta)}"#)
        }
        events.append(#"{"type":"content_block_stop","index":1}"#)
        if let stop { events.append(#"{"type":"message_delta","delta":{"stop_reason":"\#(stop)"},"usage":{"output_tokens":\#(output)}}"#) }
        return Data(events.map { "event: x\ndata: \($0)\n\n" }.joined().utf8)
    }

    private func body(_ i: Int) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: StubURLProtocol.requests[i].body) as! [String: Any]
    }

    func testARequestWithRoomIsStreamedWithItsLimitAndGivesTheSameAnswer() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = sse([#"{"headline":"#, #""Good call"}"#], stop: "end_turn")
        StubURLProtocol.handler = { _ in (200, reply) }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: StubURLProtocol.session(), usage: usage)
        let out = try await model.json(system: "Coach.", user: "Review.", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
        XCTAssertEqual(out, Out(headline: "Good call"))
        let sent = try body(0)
        XCTAssertEqual(sent["max_tokens"] as? Int, 64_000)
        XCTAssertEqual(sent["stream"] as? Bool, true)
        let config = sent["output_config"] as? [String: Any]
        XCTAssertEqual(config?["effort"] as? String, "high")
        XCTAssertNotNil(config?["format"], "the same schema request as a short one")
        XCTAssertEqual(sent["fallbacks"] as? String, "default")
        XCTAssertEqual(usage.all().map(\.outputTokens), [7])
        XCTAssertEqual(usage.all().first?.purpose, .coach)
    }

    func testEveryOtherRequestKeepsTheUsualLimitAndIsNotStreamed() async throws {
        StubURLProtocol.handler = { _ in (200, Data(#"{"content":[{"type":"text","text":"{\"headline\":\"Good call\"}"}],"stop_reason":"end_turn"}"#.utf8)) }
        let model = AnthropicModel(apiKey: "k", model: "m", session: StubURLProtocol.session())
        _ = try await model.json(system: "s", user: "u", schema: schema, effort: .low, purpose: .coach, as: Out.self)
        // Room that the usual limit already gives is the usual request.
        _ = try await model.json(system: "s", user: "u", schema: schema, effort: .low, replyTokens: 8_000, purpose: .coach, as: Out.self)
        for i in 0..<2 {
            XCTAssertEqual(try body(i)["max_tokens"] as? Int, 16_000)
            XCTAssertNil(try body(i)["stream"])
        }
        XCTAssertEqual(AnthropicModel.replyTokens, 16_000)
    }

    func testTheRoomStopsAtWhatTheModelsCanWrite() async throws {
        let reply = sse([#"{"headline":"x"}"#], stop: "end_turn")
        StubURLProtocol.handler = { _ in (200, reply) }
        let model = AnthropicModel(apiKey: "k", model: "m", session: StubURLProtocol.session())
        _ = try await model.json(system: "s", user: "u", schema: schema, effort: .high, replyTokens: 500_000, purpose: .coach, as: Out.self)
        XCTAssertEqual(try body(0)["max_tokens"] as? Int, 128_000)
        XCTAssertEqual(AnthropicModel.mostReplyTokens, 128_000)
    }

    func testAStreamedReplyCutAtTheLimitIsCutOffAndItsUsageIsLogged() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = sse([#"{"headline":"Good ca"#], stop: "max_tokens", output: 64_000)
        StubURLProtocol.handler = { _ in (200, reply) }
        let model = AnthropicModel(apiKey: "k", model: "m", session: StubURLProtocol.session(), usage: usage)
        do {
            _ = try await model.json(system: "s", user: "u", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
            XCTFail("half of an answer")
        } catch SummaryError.cutOff {
        } catch { XCTFail("\(error)") }
        XCTAssertEqual(usage.all().map(\.outputTokens), [64_000], "the owner paid for it, so the log has it")
        // A stream that ends with no stop reason is cut off too.
        let open = sse([#"{"headline":"Good ca"#], stop: nil)
        StubURLProtocol.handler = { _ in (200, open) }
        do {
            _ = try await model.json(system: "s", user: "u", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
            XCTFail("half of an answer")
        } catch SummaryError.cutOff {
        } catch { XCTFail("\(error)") }
    }

    // MARK: A stream that ends with an error

    /// The start of a reply and `characters` of its text, with no end.
    private func open(characters: Int, then last: String? = nil) -> Data {
        var events = [
            #"{"type":"message_start","message":{"model":"claude-fable-5-2","usage":{"input_tokens":200,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"\#(String(repeating: "t", count: characters / 2))"}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\#(String(repeating: "x", count: characters / 2))"}}"#,
        ]
        if let last { events.append(last) }
        return Data(events.map { "event: x\ndata: \($0)\n\n" }.joined().utf8)
    }

    private func ask(_ model: AnthropicModel) async -> (any Error)? {
        do {
            _ = try await model.json(system: "s", user: "u", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
            return nil
        } catch { return error }
    }

    func testAStreamThatEndsWithAnErrorEventStillLogsItsUsage() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = open(characters: 6_000, then: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)
        StubURLProtocol.handler = { _ in (200, reply) }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: StubURLProtocol.session(), usage: usage)
        guard case SummaryError.http(529, _)? = await ask(model) else { return XCTFail("the error of the stream is the request's error") }
        let rows = usage.all()
        XCTAssertEqual(rows.count, 1, "the provider bills what it wrote before the error")
        XCTAssertEqual(rows.first?.inputTokens, 200)
        XCTAssertEqual(rows.first?.outputTokens, 2_000, "no count from the provider: 3 characters of the reply and its thinking are a token")
        XCTAssertEqual(rows.first?.model, "claude-fable-5-2")
        XCTAssertEqual(rows.first?.purpose, .coach)
        XCTAssertEqual(AnthropicStream.charactersPerToken, 3)
    }

    func testAStreamWhoseConnectionBreaksStillLogsItsUsage() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = open(characters: 3_000)
        StubURLProtocol.handler = { _ in (200, reply) }
        let session = StubURLProtocol.session()
        StubURLProtocol.failure = { _ in URLError(.networkConnectionLost) }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: session, usage: usage)
        let error = await ask(model)
        XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        XCTAssertEqual(usage.all().map(\.inputTokens), [200])
        XCTAssertEqual(usage.all().map(\.outputTokens), [1_000])
    }

    func testAStreamWhoseTaskIsCancelledEndsAndStillLogsItsUsage() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = open(characters: 3_000)
        StubURLProtocol.handler = { _ in (200, reply) }
        let session = StubURLProtocol.session()
        StubURLProtocol.staysOpen = true
        addTeardownBlock { StubURLProtocol.staysOpen = false }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: session, usage: usage)
        // The stream is read as far as it came, and it has no end.
        let reading = XCTestExpectation(description: "the text of the stream arrived")
        reading.assertForOverFulfill = false
        let request = Task {
            try await model.streamTools(system: "s", history: [], question: "q", tools: [], purpose: .coach, execute: { _, _ in "" }, onText: { _ in reading.fulfill() })
        }
        await fulfillment(of: [reading], timeout: 10)
        request.cancel()
        guard case .failure = await request.result else { return XCTFail("a cancelled request has no answer") }
        XCTAssertEqual(usage.all().map(\.inputTokens), [200], "the provider bills what it read and wrote before the stop")
        XCTAssertEqual(usage.all().map(\.outputTokens), [1_000])
        XCTAssertEqual(usage.all().map(\.purpose), [.coach])
    }

    func testAStreamThatEndsWithNoStopReasonRecordsTheOutputTokensItCounted() async throws {
        let usage = UsageLog(directory: tempDirectory())
        let reply = open(characters: 3_000)
        StubURLProtocol.handler = { _ in (200, reply) }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: StubURLProtocol.session(), usage: usage)
        guard case SummaryError.cutOff? = await ask(model) else { return XCTFail("half of an answer") }
        XCTAssertEqual(usage.all().map(\.outputTokens), [1_000], "not the 1 token of the stream's first event")
    }

    func testARequestThatFailsBeforeItsStreamLogsNothing() async throws {
        let usage = UsageLog(directory: tempDirectory())
        StubURLProtocol.handler = { _ in (200, Data()) }
        let session = StubURLProtocol.session()
        StubURLProtocol.failure = { _ in URLError(.networkConnectionLost) }
        let model = AnthropicModel(apiKey: "k", model: "claude-fable-5-2", session: session, usage: usage)
        let error = await ask(model)
        XCTAssertNotNil(error)
        XCTAssertEqual(usage.all().count, 0, "no token is known: nothing to log")
    }

    func testTheProvidersOwnCountWinsOverTheCount() {
        var stream = AnthropicStream()
        for line in String(decoding: sse([String(repeating: "x", count: 900)], stop: "end_turn", output: 7), as: UTF8.self).split(separator: "\n") {
            _ = try? stream.feed(line: String(line))
        }
        XCTAssertEqual((stream.reply["usage"] as? [String: Any])?["output_tokens"] as? Int, 7)
    }

    func testATooLargeGrammarFallsBackWithTheSameRoom() async throws {
        let reply = sse(["```json\n", #"{"headline":"Good call"}"#, "\n```"], stop: "end_turn")
        StubURLProtocol.handler = { r in
            StubURLProtocol.requests.count == 1
                ? (400, Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"The compiled grammar is too large, which would cause performance issues."}}"#.utf8))
                : (200, reply)
        }
        let model = AnthropicModel(apiKey: "k", model: "m", session: StubURLProtocol.session())
        let out = try await model.json(system: "Coach.", user: "Review.", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
        XCTAssertEqual(out, Out(headline: "Good call"))
        XCTAssertEqual(try body(1)["max_tokens"] as? Int, 64_000)
        XCTAssertEqual(try body(1)["stream"] as? Bool, true)
        XCTAssertNil((try body(1)["output_config"] as? [String: Any])?["format"])
    }

    func testAProviderWithNoLimitOfItsOwnToSetAnswersAsItDoesWithoutTheRoom() async throws {
        struct Plain: LanguageModel {
            func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
                try JSONDecoder().decode(Output.self, from: Data(#"{"headline":"\#(effort.rawValue) \#(user)"}"#.utf8))
            }
            func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                          execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
        }
        let model: any LanguageModel = Plain()
        let out = try await model.json(system: "s", user: "u", schema: schema, effort: .high, replyTokens: 64_000, purpose: .coach, as: Out.self)
        XCTAssertEqual(out, Out(headline: "high u"))
    }
}
