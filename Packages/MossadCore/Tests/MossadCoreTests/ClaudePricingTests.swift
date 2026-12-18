import XCTest
@testable import MossadCore

/// The list prices of the Claude models, as Anthropic's pricing page gives them (read 2026-12-18:
/// https://platform.claude.com/docs/en/about-claude/pricing). Each model id has its own row: a newer model of a
/// family never changes what an older row of the usage log cost.
final class ClaudePricingTests: XCTestCase {
    /// The dollars of a million tokens of each kind.
    private func million(_ model: String) -> (input: Double, output: Double, cacheRead: Double, cacheWrite: Double) {
        func cost(input: Int = 0, output: Int = 0, read: Int = 0, write: Int = 0) -> Double {
            // Under Haiku's long-prompt limit: 50,000 tokens, scaled to a million.
            Pricing.cost(UsageEvent(date: Date(), callID: nil, service: .claude, purpose: .summary, model: model, inputTokens: input, outputTokens: output,
                                    cacheReadTokens: read, cacheWriteTokens: write)) * 20
        }
        return (cost(input: 50_000), cost(output: 50_000), cost(read: 50_000), cost(write: 50_000))
    }

    private func check(_ model: String, _ input: Double, _ output: Double, _ read: Double, _ write: Double, line: UInt = #line) {
        let p = million(model)
        XCTAssertEqual(p.input, input, accuracy: 1e-9, "\(model) input", line: line)
        XCTAssertEqual(p.output, output, accuracy: 1e-9, "\(model) output", line: line)
        XCTAssertEqual(p.cacheRead, read, accuracy: 1e-9, "\(model) cache read", line: line)
        XCTAssertEqual(p.cacheWrite, write, accuracy: 1e-9, "\(model) cache write", line: line)
    }

    func testEachCurrentModelHasItsOwnPrice() {
        check("claude-fable-5-2", 8, 40, 0.20, 10)
        check("claude-mythos-5-2", 8, 40, 0.20, 10)
        check("claude-opus-5-5", 4, 20, 0.20, 5)
        check("claude-sonnet-5-5", 2, 10, 0.10, 2.5)
        check("claude-haiku-5-5", 0.10, 0.50, 0.01, 0.125)
    }

    func testAnOlderRowKeepsThePriceOfItsOwnModel() {
        check("claude-fable-5-1", 10, 50, 0.25, 12.5)
        check("claude-mythos-5-1", 10, 50, 0.25, 12.5)
        check("claude-fable-5", 10, 50, 1, 12.5)
        check("claude-mythos-5", 10, 50, 1, 12.5)
        check("claude-opus-5", 5, 25, 0.50, 6.25)
        check("claude-sonnet-5", 2, 10, 0.20, 2.5)
        check("claude-opus-4-8", 5, 25, 0.50, 6.25)
        check("claude-opus-4-7", 5, 25, 0.50, 6.25)
        check("claude-opus-4-6", 5, 25, 0.50, 6.25)
        check("claude-opus-4-5-20251101", 5, 25, 0.50, 6.25)
        check("claude-opus-4-1-20250805", 15, 75, 1.50, 18.75)
        check("claude-opus-4-20250514", 15, 75, 1.50, 18.75)
        check("claude-sonnet-4-6", 3, 15, 0.30, 3.75)
        check("claude-sonnet-4-5-20250929", 3, 15, 0.30, 3.75)
        check("claude-sonnet-4-20250514", 3, 15, 0.30, 3.75)
        check("claude-haiku-4-5-20251001", 1, 5, 0.10, 1.25)
    }

    func testADatedSnapshotHasThePriceOfItsModel() {
        check("claude-opus-5-5-20261015", 4, 20, 0.20, 5)
        check("claude-fable-5-2-20261109", 8, 40, 0.20, 10)
    }

    /// Haiku 5.5 is priced by the length of a request's prompt: every input token of it counts, the cached ones too.
    func testAHaikuRequestWithALongPromptPaysTheHigherPrices() {
        func cost(input: Int, read: Int = 0, write: Int = 0, output: Int = 0) -> Double {
            Pricing.cost(UsageEvent(date: Date(), callID: nil, service: .claude, purpose: .summary, model: "claude-haiku-5-5", inputTokens: input, outputTokens: output,
                                    cacheReadTokens: read, cacheWriteTokens: write))
        }
        XCTAssertEqual(cost(input: 100_000, output: 1_000), 0.01 + 0.0005, accuracy: 1e-9, "up to 100,000 tokens: the base prices")
        XCTAssertEqual(cost(input: 100_001), 100_001 * 0.50 / 1_000_000, accuracy: 1e-9)
        XCTAssertEqual(cost(input: 200_000, output: 1_000), 0.10 + 0.0025, accuracy: 1e-9)
        XCTAssertEqual(cost(input: 20_000, read: 90_000), 0.01 + 0.0045, accuracy: 1e-9, "a cache hit counts in the prompt's length")
        XCTAssertEqual(cost(input: 20_000, write: 90_000), 0.01 + 0.05625, accuracy: 1e-9)
        let opus = Pricing.cost(UsageEvent(date: Date(), callID: nil, service: .claude, purpose: .summary, model: "claude-opus-5-5", inputTokens: 500_000))
        XCTAssertEqual(opus, 2, accuracy: 1e-9, "no other model has a second price")
    }

    func testAModelTheTableDoesNotKnowHasThePriceOfTheDefaultModel() {
        XCTAssertEqual(Pricing.defaultClaudeModel, AIProvider.anthropic.defaultModel)
        check("claude-made-up-9", 4, 20, 0.20, 5)
    }

    /// The read of a person on Fable 5.2: the estimate follows the table.
    func testTheReadsEstimateFollowsTheTable() {
        let price = PersonReadBacklog.price(service: .claude, model: "claude-fable-5-2")
        XCTAssertTrue(price.known)
        XCTAssertEqual(price.cost(1_000_000, 100_000), 8 + 4, accuracy: 1e-9)
    }

    /// An estimate of several requests prices each by its own prompt: two prompts of 60,000 tokens are not one of
    /// 120,000.
    func testTheReadsEstimatePricesEachRequestByItsOwnPrompt() {
        let price = PersonReadBacklog.price(service: .claude, model: "claude-haiku-5-5").cost
        let two = PersonReadBacklog.dollars(of: [(60_000, 1_000), (60_000, 1_000)], price: price)
        XCTAssertEqual(two, 2 * (0.06 * 0.10 + 0.001 * 0.50), accuracy: 0.000001)
        let long = PersonReadBacklog.dollars(of: [(120_000, 1_000)], price: price)
        XCTAssertEqual(long, 0.12 * 0.50 + 0.001 * 2.50, accuracy: 0.000001, "one long prompt pays the higher prices")
    }
}
