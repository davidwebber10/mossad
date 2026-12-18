import Foundation

/// What the one request and the verification made of one person's pack.
public struct PersonReadResult: Sendable, Equatable {
    /// The read, or nil when no point is shown: nothing is saved then.
    public var brief: PersonBrief?
    /// What the writer answered, with "P1" for the person.
    public var draft: PersonReadDraft
    /// The points that are shown, under their names in the draft, each with the ids that are lines of the person.
    public var kept: [PersonReadDraft.Point]
    public var dropped: [PersonReadDrop]
    /// The cited ids that were no line of the person in the pack, and were taken off their points.
    public var removedIDs: Int
    /// 1, or more when the provider refused a pack as too large and a smaller one was sent.
    public var requests: Int
    /// The characters sent to the writer, with its instructions.
    public var writerCharacters: Int
    /// The pack that was sent: its calls, the older calls it left out, and the characters of its conversations.
    public var packCalls: Int
    public var leftCalls: Int
    public var packCharacters: Int

    /// For the log: counts and kinds, never a word of a point.
    public var logLine: String {
        var kinds: [String: Int] = [:]
        for d in dropped { kinds[d.reason.kind, default: 0] += 1 }
        let why = kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return "\(packCalls) calls in the pack, \(leftCalls) left out; \(draft.points.count) points written, \(kept.count) shown, \(dropped.count) not shown"
            + (why.isEmpty ? "" : " (\(why))") + "; \(removedIDs) ids that are no line"
            + (brief == nil ? "; no point to show, nothing saved" : "; \(brief?.sections.count ?? 0) sections")
    }
}

public enum PersonReadError: Error, CustomStringConvertible, Equatable {
    /// The pack has no lines from 3 calls on 3 days: no pattern can stand on it.
    case thinEvidence
    /// The model cannot read 3 calls of the person at once.
    case tooLarge

    public var description: String {
        switch self {
        case .thinEvidence: "The calls have too few lines of this person for a read."
        case .tooLarge: "This model cannot read enough at once for a person's read."
        }
    }
}

/// Writes one person's read: one request with the person's conversations, then the verification in code, and the
/// read from the points that are shown. No second request, and no rule that grades a point. It saves nothing.
public struct PersonReadWriter: Sendable {
    /// What a model with a small context keeps free for its answer.
    static let replyTokens = 4_000
    /// A provider that refuses a pack as too large gets half of it, this many times.
    static let smallerTries = 2
    /// The room for the reply and its thinking. A usual reply is about 12,000 tokens; one in three passed 16,000 in
    /// the first trial with real calls, and a reply that is cut off is paid for and lost.
    public static let outputLimit = 64_000

    private let llm: any LanguageModel

    public init(llm: any LanguageModel) { self.llm = llm }

    /// Whether a provider refused a request for its size.
    static func isTooLarge(_ error: any Error) -> Bool {
        guard case SummaryError.http(let code, let body) = error, code == 400 || code == 413 else { return false }
        let text = body.lowercased()
        return ["too long", "too large", "context length", "context_length", "context window", "maximum context"].contains(where: text.contains)
    }

    /// Whether a reply ended at the provider's output limit. The other providers say it in their own error's words.
    static func isCutOff(_ error: any Error) -> Bool {
        if case SummaryError.cutOff = error { return true }
        if case ProviderError.failed(_, let message) = error { return message.contains("cut off") }
        return false
    }

    /// Whether a provider had no room for the request now: "too many requests" (429) or "overloaded" (529). Nothing
    /// is wrong with the request itself.
    static func isBusy(_ error: any Error) -> Bool {
        switch error {
        case SummaryError.http(let code, _), ProviderError.http(_, let code, _): code == 429 || code == 529
        default: false
        }
    }

    /// The pack that this model can read: the budget of a large context, or what a small context holds.
    func pack(_ evidence: PersonReadEvidence, budget: Int) async throws -> PersonReadEvidence {
        var pack = evidence.fitted(to: budget)
        if let small = llm as? any ContextLimitedModel {
            let room = await small.contextTokens() - Self.replyTokens
            while pack.canStand {
                let size = await small.tokenCount(PersonReadPrompt.writerSystem + PersonReadPrompt.writerUser(pack))
                if size <= room { break }
                // One call less at least: the loop ends.
                pack = evidence.fitted(to: min(pack.characters - 1, Int(Double(pack.characters) * Double(max(0, room)) / Double(max(1, size)))))
            }
        }
        guard pack.canStand else { throw pack.left > evidence.left ? PersonReadError.tooLarge : PersonReadError.thinEvidence }
        return pack
    }

    /// `secondTry`: asked before the one more request after a reply that was cut off, which the provider billed in
    /// full. False ends the read with that reply's error: the caller's cap has no room for another request.
    public func read(_ evidence: PersonReadEvidence, now: Date, secondTry: (@Sendable () async -> Bool)? = nil) async throws -> PersonReadResult {
        var budget = PersonReadEvidence.packCharacters, requests = 0, smaller = 0, shorter = false
        while true {
            let pack = try await pack(evidence, budget: budget)
            let user = PersonReadPrompt.writerUser(pack) + (shorter ? "\n\n" + PersonReadPrompt.shorter : "")
            requests += 1
            do {
                // No call id: the cost is the coach's own, as the read of before.
                let out = try await llm.json(system: PersonReadPrompt.writerSystem, user: user, schema: PersonReadPrompt.writerSchema, effort: .high,
                                             replyTokens: Self.outputLimit, purpose: .coach, as: PersonReadPrompt.WriterOutput.self)
                let draft = out.draft
                let verified = PersonReadRules.verify(draft, evidence: pack)
                return PersonReadResult(brief: PersonReadRules.brief(from: verified.kept, evidence: pack, now: now), draft: draft, kept: verified.kept,
                                        dropped: verified.dropped, removedIDs: verified.removed, requests: requests,
                                        writerCharacters: PersonReadPrompt.writerSystem.count + user.count, packCalls: pack.conversations.count,
                                        leftCalls: pack.left, packCharacters: pack.characters)
            } catch where Self.isTooLarge(error) && smaller < Self.smallerTries {
                smaller += 1
                budget = pack.characters / 2
            } catch where Self.isCutOff(error) && !shorter {
                // One more try, told to be shorter. A second cut-off is the person's failure.
                if let secondTry, !(await secondTry()) { throw error }
                shorter = true
            }
        }
    }
}

extension PersonReadWriter {
    /// The model of the read, with no key: exactly the model that the caller chose for this work. Nil when the
    /// provider has no model for that choice.
    public static func plan(provider: AIProvider, chosen: String) -> (name: String, service: UsageEvent.Service)? {
        let name = provider.resolvedModel(chosen)
        guard !name.isEmpty else { return nil }
        let service: UsageEvent.Service = switch provider {
        case .anthropic: .claude
        case .openai: .openai
        case .openrouter: .openrouter
        case .localServer, .apple: .local
        }
        return (name, service)
    }

    /// The model itself. Nil when the provider needs a key that is not there, or has no model chosen.
    public static func model(provider: AIProvider, chosen: String, key: String?, usage: UsageLog?, serverURL: URL = LocalServer.ollama)
        -> (llm: any LanguageModel, name: String, service: UsageEvent.Service)? {
        guard key?.nonBlank != nil || !provider.requiresKey, let plan = plan(provider: provider, chosen: chosen) else { return nil }
        return (provider.model(plan.name, apiKey: key, usage: usage, serverURL: serverURL), plan.name, plan.service)
    }
}
