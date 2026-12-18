import XCTest
@testable import MossadCore

/// A model whose requests of the reads the test holds and lets go by person. A request tells its person by the
/// first name in the pack. No clock: the test waits for what happened, never for a time.
class HeldReadModel: LanguageModel, @unchecked Sendable {
    enum Answer: Sendable { case good, fails, busy, cutOff }

    /// The dollars of the run, as a usage log would have them.
    final class Dollars: @unchecked Sendable {
        private let lock = NSLock()
        private var dollars = 0.0
        var now: Double { lock.withLock { dollars } }
        func add(_ d: Double) { lock.withLock { dollars += d } }
    }

    private let lock = NSLock()
    private var waiting: [String: CheckedContinuation<Answer, any Error>] = [:]
    private var stopped: Set<String> = []
    private var names: [String] = []
    private var texts: [String: String] = [:]
    private var out: Set<String> = []
    private var high = 0
    private var cancels = 0
    private var arrivals: [(count: Int, seen: XCTestExpectation)] = []
    private var cancelWaits: [(count: Int, seen: XCTestExpectation)] = []
    /// Answers that are given at once, by first name, in their order. With `all`, every other request too.
    private var plan: [String: [Answer]] = [:]
    private var all: Answer?
    /// A client that does not end when its task is cancelled.
    private let deaf: Bool
    /// What a reply costs, and what a request that was cancelled in its stream costs.
    var dollars: Dollars?
    var price = 1.0
    var cancelPrice = 0.5

    init(answers all: Answer? = nil, deaf: Bool = false) {
        self.all = all
        self.deaf = deaf
    }

    /// The first names of the requests, in the order they arrived.
    var asked: [String] { lock.withLock { names } }
    /// The people whose requests are out now, and the most that were out at the same time.
    var flying: Set<String> { lock.withLock { out } }
    var most: Int { lock.withLock { high } }
    var cancelled: Int { lock.withLock { cancels } }
    /// What the last request of a person sent.
    func pack(_ first: String) -> String { lock.withLock { texts[first] ?? "" } }

    func resetMost() { lock.withLock { high = out.count } }
    func answer(_ first: String, with answers: [Answer]) { lock.withLock { plan[first] = answers } }

    /// Fulfilled when `n` requests arrived in all.
    func arrived(_ n: Int) -> XCTestExpectation {
        let seen = XCTestExpectation(description: "\(n) requests arrived")
        lock.withLock {
            if names.count >= n { seen.fulfill() } else { arrivals.append((n, seen)) }
        }
        return seen
    }

    /// Fulfilled when `n` requests were told that their task is cancelled.
    func sawCancel(_ n: Int) -> XCTestExpectation {
        let seen = XCTestExpectation(description: "\(n) requests cancelled")
        lock.withLock {
            if cancels >= n { seen.fulfill() } else { cancelWaits.append((n, seen)) }
        }
        return seen
    }

    /// Lets the request of a person go with an answer.
    func release(_ first: String, _ answer: Answer = .good, file: StaticString = #filePath, line: UInt = #line) {
        let c = lock.withLock { waiting.removeValue(forKey: first) }
        guard let c else { return XCTFail("no request of \(first) is out", file: file, line: line) }
        c.resume(returning: answer)
    }

    static func first(in user: String) -> String {
        guard let r = user.range(of: "P1's first name: ") else { return "" }
        return String(user[r.upperBound...].prefix { $0 != "." })
    }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        try await json(system: system, user: user, schema: schema, effort: effort, replyTokens: 0, purpose: purpose, as: Output.self)
    }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, replyTokens: Int, purpose: UsageEvent.Purpose,
                                 as: Output.Type) async throws -> Output {
        let first = Self.first(in: user)
        lock.withLock { texts[first] = user }
        defer { lock.withLock { _ = out.remove(first) } }
        let answer: Answer
        do {
            answer = try await hold(first)
        } catch {
            dollars?.add(cancelPrice)
            throw error
        }
        switch answer {
        case .fails: throw SummaryError.http(500, "")
        case .busy: throw SummaryError.http(429, "rate_limit_error")
        case .cutOff:
            dollars?.add(price)
            throw SummaryError.cutOff
        case .good:
            dollars?.add(price)
            return try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: PersonReadWriterTests.draft()))
        }
    }

    private func hold(_ first: String) async throws -> Answer {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Answer, any Error>) in
                var now: Result<Answer, any Error>?
                var seen: [XCTestExpectation] = []
                lock.withLock {
                    names.append(first)
                    out.insert(first)
                    high = max(high, out.count)
                    seen = arrivals.filter { $0.count <= names.count }.map(\.seen)
                    arrivals.removeAll { $0.count <= names.count }
                    if stopped.contains(first), !deaf {
                        now = .failure(CancellationError())
                    } else if var planned = plan[first], !planned.isEmpty {
                        now = .success(planned.removeFirst())
                        plan[first] = planned
                    } else if let all {
                        now = .success(all)
                    } else {
                        waiting[first] = c
                    }
                }
                seen.forEach { $0.fulfill() }
                if let now { c.resume(with: now) }
            }
        } onCancel: {
            var seen: [XCTestExpectation] = []
            let c: CheckedContinuation<Answer, any Error>? = lock.withLock {
                stopped.insert(first)
                cancels += 1
                seen = cancelWaits.filter { $0.count <= cancels }.map(\.seen)
                cancelWaits.removeAll { $0.count <= cancels }
                return deaf ? nil : waiting.removeValue(forKey: first)
            }
            seen.forEach { $0.fulfill() }
            c?.resume(throwing: CancellationError())
        }
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}

/// The same model with a small context: 4 characters are a token, and every pack of the tests fits.
final class HeldSmallReadModel: HeldReadModel, ContextLimitedModel, @unchecked Sendable {
    func contextTokens() async -> Int { 1_000_000 }
    func tokenCount(_ text: String) async -> Int { text.count / 4 }
}

/// What a run told the test, in its order, with a wait for the n-th.
final class RunMarks<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Value] = []
    private var waits: [(count: Int, seen: XCTestExpectation)] = []

    var values: [Value] { lock.withLock { all } }

    func add(_ value: Value) {
        var seen: [XCTestExpectation] = []
        lock.withLock {
            all.append(value)
            seen = waits.filter { $0.count <= all.count }.map(\.seen)
            waits.removeAll { $0.count <= all.count }
        }
        seen.forEach { $0.fulfill() }
    }

    func count(_ n: Int) -> XCTestExpectation {
        let seen = XCTestExpectation(description: "\(n) marks")
        lock.withLock {
            if all.count >= n { seen.fulfill() } else { waits.append((n, seen)) }
        }
        return seen
    }
}

/// A switch that the test turns, read from the run.
final class TurnedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isOn: Bool { lock.withLock { on } }
    func set(_ value: Bool = true) { lock.withLock { on = value } }
}
