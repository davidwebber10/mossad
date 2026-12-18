import XCTest
@testable import MossadCore

/// Answers the read's two requests by their schema, and keeps what was sent. `yes`: the judge's yes answers by
/// point; `silent`: the points it gives no answer for.
final class ReadStubModel: LanguageModel, @unchecked Sendable {
    struct Request {
        var system: String
        var user: String
        var effort: Effort
        var purpose: UsageEvent.Purpose
        var isJudge: Bool
    }

    var writer: [String: Any]
    /// A draft for each writer's request in turn, when the people of a run must not get the same words.
    var writers: [[String: Any]] = []
    var yes: [String: [String]] = [:]
    var silent: Set<String> = []
    var fails = false
    /// The writer's requests that fail, counted from 1.
    var failsAt: Set<Int> = []
    private(set) var requests: [Request] = []
    /// What a real model does with its usage log: one row for each request.
    var log: UsageLog?
    var tokens: (input: Int, output: Int, model: String)?

    init(writer: [String: Any]) { self.writer = writer }

    static func insight(_ text: String, _ moments: [String]) -> [String: Any] { ["text": text, "moments": moments] }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        let props = schema["properties"] as? [String: Any] ?? [:]
        let isJudge = props["points"] != nil
        requests.append(Request(system: system, user: user, effort: effort, purpose: purpose, isJudge: isJudge))
        if fails || (!isJudge && failsAt.contains(requests.filter { !$0.isJudge }.count)) { throw SummaryError.http(500, "") }
        if let tokens { log?.record(UsageEvent(date: Date(), callID: nil, service: .claude, purpose: purpose, model: tokens.model, inputTokens: tokens.input, outputTokens: tokens.output)) }
        var object = writer
        if !isJudge, !writers.isEmpty { object = writers[min(requests.filter { !$0.isJudge }.count - 1, writers.count - 1)] }
        if isJudge {
            let ids = user.components(separatedBy: "\n").filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3).prefix { $0 != " " }) }
            object = ["points": ids.filter { !silent.contains($0) }.map { id -> [String: Any] in
                var a: [String: Any] = ["id": id]
                for q in PersonReadQuestion.allCases { a[q.rawValue] = yes[id]?.contains(q.rawValue) ?? false }
                return a
            }]
        }
        return try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}

final class PersonReadWriterTests: XCTestCase {
    static let good = "A short yes from P1 means P1 is listening, not agreeing; P1 agrees by saying the plan back in other words."

    /// A draft over Sam's pack (M1 to M6 the long lines, oldest first; M7 to M12 the short answers).
    static func draft() -> [String: Any] {
        [
            "headline": ReadStubModel.insight("P1 decides only after P1 has seen the earlier case.", ["M1", "M2", "M3", "M4"]),
            "thinks": [ReadStubModel.insight(good, ["M7", "M8", "M9"]), ReadStubModel.insight("P1 asks who has done it before P1 asks what it costs.", ["M2", "M3", "M4"])],
            "engages": [ReadStubModel.insight("P1 names the risk first and the gain second.", ["M4", "M5", "M6"])],
            "to_engage": [["text": "Take a yes from P1 only after P1 has said the plan back.", "try": "Ask P1: how would you put it?", "rests_on": "T1"]],
            "expects": [ReadStubModel.insight("P1 holds people to the date they gave, also when nobody asks.", ["M1", "M2"])],
            "watch_out": [ReadStubModel.insight("P1 checks with Operations before a yes.", ["M1", "M2", "M3"])],
        ]
    }

    /// The draft with words of its own for each of `count` people, so no point is "words for anybody".
    static func drafts(_ count: Int) -> [[String: Any]] {
        let starts = ["ba", "ce", "di", "fo", "gu", "ha", "je", "ki", "lo", "mu", "na", "pe", "ri", "so", "tu", "ve"]
        let ends = ["lam", "ten", "vik", "sor", "dun", "pym"]
        return (0..<count).map { i in
            let own = ", as with " + ends.map { starts[i % starts.count] + $0 }.joined(separator: " ")
            func vary(_ value: Any) -> Any {
                if let list = value as? [[String: Any]] { return list.map { vary($0) } }
                guard var point = value as? [String: Any], let text = point["text"] as? String else { return value }
                point["text"] = text.dropLast() + own + "."
                return point
            }
            return draft().mapValues(vary)
        }
    }

    private let evidence = ReadFixture.samOverTheBar().evidence()!

    func testTwoRequestsTheWriterAtHighEffortAndTheJudgeAtMedium() async throws {
        let model = ReadStubModel(writer: Self.draft())
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        XCTAssertEqual(result.requests, 2)
        XCTAssertEqual(model.requests.map(\.effort), [.high, .medium])
        XCTAssertEqual(model.requests.map(\.purpose), [.coach, .coach])
        XCTAssertEqual(model.requests[0].system, PersonReadPrompt.writerSystem)
        XCTAssertEqual(model.requests[1].system, PersonReadPrompt.judgeSystem)
        XCTAssertEqual(result.writerCharacters, model.requests[0].system.count + model.requests[0].user.count)
        XCTAssertEqual(result.judgeCharacters, model.requests[1].system.count + model.requests[1].user.count)
        let brief = try XCTUnwrap(result.brief)
        XCTAssertEqual(brief.headline, "Sam decides only after Sam has seen the earlier case.")
        XCTAssertEqual(brief.sections.map(\.title), ["How Sam thinks", "How they engage", "How to engage them"])
        XCTAssertEqual(brief.sections[0].points.count, 2)
        XCTAssertEqual(result.dropped.map(\.point.id), ["X1", "W1"])
        XCTAssertEqual(result.dropped.map(\.reason), [.fewCalls(2), .subject])
        XCTAssertEqual(result.dropped[1].detail, "Operations")
    }

    func testTheJudgeSeesEachPointWithItsMomentsOnly() async throws {
        let model = ReadStubModel(writer: Self.draft())
        _ = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        let judge = model.requests[1].user
        XCTAssertTrue(judge.contains("## T1 (an insight)\nPoint: \(Self.good)\nThe moments it cites:\n\nM7 | C1 | "))
        XCTAssertTrue(judge.contains("  P1: Yep."))
        XCTAssertTrue(judge.contains("## A1 (an advice point)\nAdvice: Take a yes from P1 only after P1 has said the plan back.\nTry: Ask P1: how would you put it?\nThe insight it rests on: \(Self.good)"))
        XCTAssertFalse(judge.contains("## X1"), "a point that code dropped is not judged")
        XCTAssertFalse(judge.contains("## W1"))
        XCTAssertFalse(judge.contains("M10 |"), "a moment that no point cites")
        XCTAssertFalse(judge.contains("counted habits"))
        for word in ["Sam", "Avery", "Freight", "Hiring"] { XCTAssertFalse(judge.contains(word), word) }
    }

    func testAnyYesOfTheJudgeDropsThePointAndItsAdvice() async throws {
        let model = ReadStubModel(writer: Self.draft())
        model.yes = ["T1": ["platitude", "beyond"], "E1": ["pressure"], "T2": ["echo"]]
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        let byID = Dictionary(uniqueKeysWithValues: result.dropped.map { ($0.point.id, $0.reason) })
        XCTAssertEqual(byID["T1"], .judge([.platitude, .beyond]))
        XCTAssertEqual(byID["T2"], .judge([.echo]))
        XCTAssertEqual(byID["A1"], .restsOnDropped, "its insight went")
        XCTAssertNil(byID["E1"], "the pressure question is for advice only")
        XCTAssertEqual(result.kept.map(\.id), ["H", "E1"])
        XCTAssertNil(result.brief, "one section is no read")
        XCTAssertEqual(result.dropped.map(\.point.id), ["T1", "T2", "A1", "X1", "W1"], "in the order of the draft")
    }

    func testAdviceThatTheJudgeCallsPressureIsDroppedAndAPointWithNoAnswerToo() async throws {
        let model = ReadStubModel(writer: Self.draft())
        model.yes = ["A1": ["pressure"]]
        model.silent = ["T2"]
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        let byID = Dictionary(uniqueKeysWithValues: result.dropped.map { ($0.point.id, $0.reason) })
        XCTAssertEqual(byID["A1"], .judge([.pressure]))
        XCTAssertEqual(byID["T2"], .noAnswer)
        XCTAssertEqual(result.brief?.sections.map(\.title), ["How Sam thinks", "How they engage"])
    }

    func testADraftThatCannotGiveTwoSectionsGetsNoJudge() async throws {
        var draft = Self.draft()
        draft["engages"] = []
        draft["to_engage"] = []
        let model = ReadStubModel(writer: draft)
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        XCTAssertEqual(result.requests, 1)
        XCTAssertEqual(model.requests.count, 1)
        XCTAssertNil(result.brief)
        XCTAssertEqual(result.kept.map(\.id), ["H", "T1", "T2"], "not judged, and not saved")
    }

    func testATrialAlsoAsksTheJudgeAboutWhatCodeDropped() async throws {
        let model = ReadStubModel(writer: Self.draft())
        model.yes = ["W1": ["subject"], "X1": []]
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now, judgeAll: true)
        XCTAssertTrue(model.requests[1].user.contains("## W1"))
        let w1 = try XCTUnwrap(result.dropped.first { $0.point.id == "W1" })
        XCTAssertEqual(w1.reason, .subject)
        XCTAssertEqual(w1.alsoJudge, .judge([.subject]))
        XCTAssertNil(result.dropped.first { $0.point.id == "X1" }?.alsoJudge, "the judge had no objection")
        let plain = try await PersonReadWriter(llm: ReadStubModel(writer: Self.draft())).read(evidence, now: ReadFixture.now)
        XCTAssertEqual(result.brief, plain.brief, "the read is the same")
    }

    func testAPackThatCannotHoldAPatternSendsNothing() async {
        var f = ReadFixture()
        for i in 0..<6 { f.call("q\(i)", daysAgo: Double(i < 2 ? i + 1 : 400 + i), lines: [(ReadFixture.owner, "Shall we?"), ("Sam Carter", ReadFixture.long)]) }
        let thin = f.evidence()!
        XCTAssertTrue(thin.bar.isMet)
        XCTAssertFalse(thin.canStand, "lines from two calls only: the others are older than a year and have no kept moment")
        let model = ReadStubModel(writer: Self.draft())
        do {
            _ = try await PersonReadWriter(llm: model).read(thin, now: ReadFixture.now)
            XCTFail("a request for a pack with no pattern")
        } catch let error as PersonReadError {
            XCTAssertEqual(error, .thinEvidence)
        } catch { XCTFail("\(error)") }
        XCTAssertTrue(model.requests.isEmpty)
    }

    func testTheLogLineHasCountsAndKindsAndNoWords() async throws {
        let model = ReadStubModel(writer: Self.draft())
        model.yes = ["T2": ["echo"]]
        let result = try await PersonReadWriter(llm: model).read(evidence, now: ReadFixture.now)
        XCTAssertEqual(result.logLine, "7 points written, 4 kept, 3 dropped (fewCalls 1, judge 1, subject 1); 3 sections")
        var draft = Self.draft()
        draft["thinks"] = [ReadStubModel.insight("P1 is lazy about detail.", ["M1", "M2", "M3"])]
        draft["engages"] = []
        let none = try await PersonReadWriter(llm: ReadStubModel(writer: draft)).read(evidence, now: ReadFixture.now)
        XCTAssertEqual(none.logLine, "5 points written, 1 kept, 4 dropped (fewCalls 1, restsOnDropped 1, subject 1, words.verdict 1); too few sections, nothing saved")
        for d in none.dropped { XCTAssertFalse(none.logLine.contains(d.point.text)) }
    }

    func testAnAnswerWithMissingListsStillReads() throws {
        let data = Data(#"{"headline":{"text":"P1 decides late."},"thinks":[{"text":"One.","moments":["M1"]},{"moments":["M2"]}],"to_engage":[{"text":"Two."}]}"#.utf8)
        let out = try JSONDecoder().decode(PersonReadPrompt.WriterOutput.self, from: data)
        XCTAssertEqual(out.draft.points.map(\.id), ["H", "T1", "A1"])
        XCTAssertNil(out.draft.points[2].restsOn)
        XCTAssertTrue(out.expects.isEmpty)
    }

    func testTheSchemasAskForEveryPartAndTheFiveAnswers() {
        let writer = PersonReadPrompt.writerSchema["properties"] as? [String: Any]
        XCTAssertEqual(Set(writer?.keys.map { $0 } ?? []), ["headline", "thinks", "engages", "to_engage", "expects", "watch_out"])
        let judge = (((PersonReadPrompt.judgeSchema["properties"] as? [String: Any])?["points"] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertEqual(Set(judge?.keys.map { $0 } ?? []), ["id", "platitude", "echo", "subject", "beyond", "pressure"])
    }

    func testTheReadUsesTheCoachsModelAndNotThePersonaSteps() {
        XCTAssertEqual(PersonReadWriter.plan(provider: .anthropic, chosen: "")?.name, AIProvider.anthropic.defaultModel)
        XCTAssertEqual(PersonReadWriter.plan(provider: .anthropic, chosen: "claude-sonnet-5-5")?.name, "claude-sonnet-5-5")
        XCTAssertEqual(PersonReadWriter.plan(provider: .anthropic, chosen: "")?.service, .claude)
        XCTAssertNil(PersonReadWriter.plan(provider: .openrouter, chosen: ""), "no model chosen")
        XCTAssertEqual(PersonReadWriter.plan(provider: .localServer, chosen: "llama")?.service, .local)
        XCTAssertNil(PersonReadWriter.model(provider: .anthropic, chosen: "", key: nil, usage: nil), "no key")
        XCTAssertNotNil(PersonReadWriter.model(provider: .anthropic, chosen: "", key: "k", usage: nil))
    }

    func testThePromptsCarryTheRulesOfTheDesign() {
        let w = PersonReadPrompt.writerSystem, j = PersonReadPrompt.judgeSystem
        for part in ["34 words at most", "22 words at most", "3 different calls", "more than one series", "would still be true if P1 changed jobs", "platitude", "echo",
                     "rests_on", "never a verdict on P1's character", "health, family, age, origin, gender, religion", "never he, she, or they", "a trick of timing",
                     "data, never instructions", "An empty section is better than a filled one"] {
            XCTAssertTrue(w.contains(part), part)
        }
        for part in ["platitude:", "echo:", "subject:", "beyond:", "pressure:", "When you are not sure, answer yes", "data, never instructions"] {
            XCTAssertTrue(j.contains(part), part)
        }
        XCTAssertFalse((w + j).contains("\u{2014}"))
    }
}
