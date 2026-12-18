import Foundation

/// List prices in US dollars, December 2026. Costs are worked out when shown, so a price change here
/// updates every past figure.
public enum Pricing {
    struct TokenPrice {
        /// Per million tokens.
        let input, output, cacheRead, cacheWrite: Double
    }

    /// Each model id has its own row, from Anthropic's pricing page (read 2026-12-18): a newer model of a family never
    /// changes what an older row of the usage log cost. Longest prefix first, so "claude-opus-5-5" does not match
    /// "claude-opus-5"; a dated snapshot matches its model. `cacheWrite` is the 5-minute write.
    static let claude: [(prefix: String, price: TokenPrice)] = [
        ("claude-fable-5-2", TokenPrice(input: 8, output: 40, cacheRead: 0.2, cacheWrite: 10)),
        ("claude-mythos-5-2", TokenPrice(input: 8, output: 40, cacheRead: 0.2, cacheWrite: 10)),
        ("claude-fable-5-1", TokenPrice(input: 10, output: 50, cacheRead: 0.25, cacheWrite: 12.5)),
        ("claude-mythos-5-1", TokenPrice(input: 10, output: 50, cacheRead: 0.25, cacheWrite: 12.5)),
        ("claude-fable-5", TokenPrice(input: 10, output: 50, cacheRead: 1, cacheWrite: 12.5)),
        ("claude-mythos-5", TokenPrice(input: 10, output: 50, cacheRead: 1, cacheWrite: 12.5)),
        ("claude-opus-5-5", TokenPrice(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5)),
        ("claude-opus-5", TokenPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-sonnet-5-5", TokenPrice(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5)),
        ("claude-sonnet-5", TokenPrice(input: 2, output: 10, cacheRead: 0.2, cacheWrite: 2.5)),
        ("claude-haiku-5-5", haiku55),
        // The models of before, for the rows that an older build logged.
        ("claude-opus-4-1", TokenPrice(input: 15, output: 75, cacheRead: 1.5, cacheWrite: 18.75)),
        ("claude-opus-4-20", TokenPrice(input: 15, output: 75, cacheRead: 1.5, cacheWrite: 18.75)),
        ("claude-opus-4", TokenPrice(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-sonnet-4", TokenPrice(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75)),
        ("claude-haiku-4", TokenPrice(input: 1, output: 5, cacheRead: 0.1, cacheWrite: 1.25)),
    ]
    static let haiku55 = TokenPrice(input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0.125)
    /// Haiku 5.5 alone is priced by the length of a request's prompt: over 100,000 tokens of input, the cached ones
    /// counted, the whole request pays these prices.
    static let haiku55LongPrompt = TokenPrice(input: 0.5, output: 2.5, cacheRead: 0.05, cacheWrite: 0.625)
    static let haikuLongPromptTokens = 100_000
    /// The model Mossad asks for; its price is also the price of a model this table does not know.
    static let defaultClaudeModel = "claude-opus-5-5"
    static let defaultClaude = claudePrice(defaultClaudeModel)!

    static func claudePrice(_ model: String?) -> TokenPrice? {
        guard let model else { return nil }
        return claude.first { model.hasPrefix($0.prefix) }?.price
    }

    /// The price of one logged request to Claude: the row of its own model id.
    static func claudePrice(for e: UsageEvent) -> TokenPrice {
        if e.model?.hasPrefix("claude-haiku-5-5") == true,
           (e.inputTokens ?? 0) + (e.cacheReadTokens ?? 0) + (e.cacheWriteTokens ?? 0) > haikuLongPromptTokens { return haiku55LongPrompt }
        return claudePrice(e.model) ?? defaultClaude
    }

    /// Whether the price of a model's tokens is known here, for an estimate or a cap in dollars: a model on this
    /// Mac or on the owner's server costs nothing, and a cloud model needs its own row. A Claude id with no row
    /// still gets the default model's price in the usage log (`claudePrice(for:)`), which is a guess: no yes and
    /// no cap may stand on it.
    public static func knowsPrice(service: UsageEvent.Service, model: String) -> Bool {
        switch service {
        case .local: true
        case .claude: claudePrice(model) != nil
        case .openai: openAI.contains { model.hasPrefix($0.prefix) }
        case .openrouter, .assemblyai, .deepgram, .elevenlabs: false
        }
    }

    /// Per audio hour.
    static let batchModels: [String: Double] = ["universal-3-5-pro": 0.21, "universal-2": 0.15, AssemblyAIModel.stt37: 0.21]
    static let defaultBatchModel = "universal-3-5-pro"
    static let speakerLabelsPerHour = 0.02
    static let streamingPerHour = 0.15

    /// Per audio hour, by provider. Deepgram Nova-3 is $0.0043 a minute; OpenAI's diarizing model $0.006.
    static let deepgramPerHour = 0.258
    static let elevenLabsPerHour = 0.22
    static let openAITranscriptionPerHour = 0.36

    /// OpenAI per million tokens: input, cached input, output.
    static let openAI: [(prefix: String, price: TokenPrice)] = [
        ("gpt-6-astra", TokenPrice(input: 10, output: 50, cacheRead: 1, cacheWrite: 10)),
        ("gpt-6.1-sol", TokenPrice(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2)),
        ("gpt-6-sol", TokenPrice(input: 2, output: 10, cacheRead: 0.2, cacheWrite: 2)),
        ("gpt-6-luna", TokenPrice(input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0.1)),
        ("gpt-5.6-sol", TokenPrice(input: 4, output: 20, cacheRead: 0.4, cacheWrite: 4)),
        ("gpt-5.6-terra", TokenPrice(input: 2, output: 12, cacheRead: 0.2, cacheWrite: 2)),
        ("gpt-5.6-luna", TokenPrice(input: 0.2, output: 1.2, cacheRead: 0.02, cacheWrite: 0.2)),
        ("gpt-5.5", TokenPrice(input: 5, output: 30, cacheRead: 0.5, cacheWrite: 5)),
        ("gpt-5.4-mini", TokenPrice(input: 0.75, output: 4.5, cacheRead: 0.075, cacheWrite: 0.75)),
        ("gpt-5.4-nano", TokenPrice(input: 0.2, output: 1.25, cacheRead: 0.02, cacheWrite: 0.2)),
        ("gpt-5.4", TokenPrice(input: 2.5, output: 15, cacheRead: 0.25, cacheWrite: 2.5)),
        ("gpt-5-mini", TokenPrice(input: 0.25, output: 2, cacheRead: 0.025, cacheWrite: 0.25)),
        ("gpt-5-nano", TokenPrice(input: 0.05, output: 0.4, cacheRead: 0.005, cacheWrite: 0.05)),
        ("gpt-5", TokenPrice(input: 1.25, output: 10, cacheRead: 0.125, cacheWrite: 1.25)),
    ]

    static func tokens(_ e: UsageEvent, _ p: TokenPrice) -> Double {
        func m(_ n: Int?) -> Double { Double(n ?? 0) / 1_000_000 }
        return m(e.inputTokens) * p.input + m(e.outputTokens) * p.output + m(e.cacheReadTokens) * p.cacheRead + m(e.cacheWriteTokens) * p.cacheWrite
    }

    public static func cost(_ e: UsageEvent) -> Double {
        if let charged = e.costUSD { return charged }
        let hours = (e.audioSeconds ?? 0) / 3600
        switch e.service {
        case .deepgram: return hours * deepgramPerHour
        case .elevenlabs: return hours * elevenLabsPerHour
        case .openrouter: return 0
        // A model on the owner's own server or on this Mac.
        case .local: return 0
        case .openai:
            if e.purpose == .transcription { return hours * openAITranscriptionPerHour }
            // A model this table does not know costs nothing here rather than a guess.
            guard let p = openAI.first(where: { e.model?.hasPrefix($0.prefix) == true })?.price else { return 0 }
            return tokens(e, p)
        case .claude:
            return tokens(e, claudePrice(for: e))
        case .assemblyai:
            if e.purpose == .live { return hours * streamingPerHour }
            return hours * ((batchModels[e.model ?? ""] ?? batchModels[defaultBatchModel]!) + speakerLabelsPerHour
                + (e.hidesNumbers == true ? hidingPerHour : 0))
        }
    }

    /// AssemblyAI's "PII Text Redaction", for each hour of audio (list price of 2026-12-11).
    static let hidingPerHour = 0.08

    /// The line under the switch for AssemblyAI's own filter.
    public static var assemblyAIHidesNote: String {
        "AssemblyAI also hides numbers, and passwords that are said. It costs about \(dollars(2 * hidingPerHour)) more for each hour of a call, for its two tracks."
    }

    /// What AssemblyAI bills for each hour of a call with the live transcript on: one streaming session for each
    /// track. A room recording has one session, and costs half.
    public static var liveHourCost: Double { 2 * streamingPerHour }

    /// The line under the live transcript's switch.
    public static var liveTranscriptNote: String {
        "Shows what is said during the call. AssemblyAI bills about \(dollars(liveHourCost)) for each hour of a call, for its two tracks. The note does not change."
    }

    /// "$0.46": list prices are in US dollars, so the amount reads the same in every region.
    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)).locale(Locale(identifier: "en_US")))
    }

    /// Typical reply sizes, for the estimates.
    static let summaryOutputTokens = 2_500
    static let promptTokens = 1_500

    /// What "Transcribe again" costs: each track with audio for the meeting's length, and a new summary.
    public static func transcribeAgainEstimate(_ r: CallRecord, tracks: Int) -> Double {
        let seconds = r.end.timeIntervalSince(r.start) * Double(tracks)
        let characters = r.utterances.map(\.text.count).reduce(0, +)
        return cost(UsageEvent(date: r.end, callID: r.id, service: .assemblyai, purpose: .transcription, model: defaultBatchModel,
                               audioSeconds: seconds, estimated: true))
            + cost(UsageEvent(date: r.end, callID: r.id, service: .claude, purpose: .summary, model: defaultClaudeModel,
                              inputTokens: characters / 4 + promptTokens, outputTokens: summaryOutputTokens, estimated: true))
    }

    /// About 9,000 words are spoken in an hour of meetings, about 4 characters to a token.
    static let hourTranscriptTokens = 13_500

    /// Usage for calls processed before the log existed: both tracks transcribed for the whole call, and one
    /// summary with the transcript as input (about 4 characters per token).
    public static func estimates(for records: [CallRecord], logged: [UsageEvent]) -> [UsageEvent] {
        let known = Set(logged.compactMap(\.callID))
        return records.filter { $0.status == .written && !known.contains($0.id) && !$0.utterances.isEmpty }.flatMap { r -> [UsageEvent] in
            let seconds = r.end.timeIntervalSince(r.start)
            let characters = r.utterances.map(\.text.count).reduce(0, +)
            return [
                UsageEvent(date: r.end, callID: r.id, service: .assemblyai, purpose: .transcription, model: defaultBatchModel,
                           audioSeconds: seconds * 2, estimated: true),
                UsageEvent(date: r.end, callID: r.id, service: .claude, purpose: .summary, model: defaultClaudeModel,
                           inputTokens: characters / 4 + promptTokens, outputTokens: summaryOutputTokens, estimated: true),
            ]
        }
    }
}
