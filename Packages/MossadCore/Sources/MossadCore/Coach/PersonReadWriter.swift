import Foundation

/// What the two requests and the checks made of one person's pack.
public struct PersonReadResult: Sendable, Equatable {
    /// The read, or nil when fewer than 2 sections passed: nothing is saved then.
    public var brief: PersonBrief?
    /// What the writer answered, with "P1" for the person.
    public var draft: PersonReadDraft
    /// The points that passed every check, under their names in the draft.
    public var kept: [PersonReadDraft.Point]
    public var dropped: [PersonReadDrop]
    public var requests: Int
    /// The characters sent to the writer and to the judge, each with its instructions.
    public var writerCharacters: Int
    public var judgeCharacters: Int

    /// For the log: counts and kinds, never a word of a point.
    public var logLine: String {
        var kinds: [String: Int] = [:]
        for d in dropped { kinds[d.reason.kind, default: 0] += 1 }
        let why = kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let sections = brief?.sections.count ?? 0
        return "\(draft.points.count) points written, \(kept.count) kept, \(dropped.count) dropped" + (why.isEmpty ? "" : " (\(why))")
            + (brief == nil ? "; too few sections, nothing saved" : "; \(sections) sections")
    }
}

public enum PersonReadError: Error, CustomStringConvertible, Equatable {
    /// The pack has no lines from 3 calls on 3 days: no pattern can stand on it.
    case thinEvidence
    /// A model with a small context cannot read the pack.
    case tooLarge

    public var description: String {
        switch self {
        case .thinEvidence: "The calls have too few moments of this person for a read."
        case .tooLarge: "This model cannot read enough at once for a person's read."
        }
    }
}

/// Writes one person's read: the writer's request, the checks in code, the judge's request, and the read from the
/// points that passed all of them. It saves nothing.
public struct PersonReadWriter: Sendable {
    private let llm: any LanguageModel

    public init(llm: any LanguageModel) { self.llm = llm }

    /// `judgeAll`: the judge also sees the points that code already dropped, when they have moments, so a trial
    /// shows both views of each point. The read is the same either way.
    public func read(_ evidence: PersonReadEvidence, now: Date, judgeAll: Bool = false) async throws -> PersonReadResult {
        guard evidence.canStand else { throw PersonReadError.thinEvidence }
        let user = PersonReadPrompt.writerUser(evidence)
        if let small = llm as? any ContextLimitedModel {
            let size = await small.tokenCount(PersonReadPrompt.writerSystem + user)
            guard size + 4_000 <= (await small.contextTokens()) else { throw PersonReadError.tooLarge }
        }
        // No call id: the cost is the coach's own, as the read of before.
        let out = try await llm.json(system: PersonReadPrompt.writerSystem, user: user, schema: PersonReadPrompt.writerSchema, effort: .high, purpose: .coach,
                                     as: PersonReadPrompt.WriterOutput.self)
        let draft = out.draft
        var result = PersonReadResult(brief: nil, draft: draft, kept: [], dropped: [], requests: 1,
                                      writerCharacters: PersonReadPrompt.writerSystem.count + user.count, judgeCharacters: 0)
        let table = evidence.table
        var (kept, dropped) = PersonReadRules.check(draft, evidence: evidence)
        let orphans = PersonReadRules.withoutOrphans(kept)
        kept = orphans.kept
        dropped += orphans.dropped

        // The judge reads only what can still be in a read: no request for a draft that cannot give 2 sections.
        let enough = PersonReadRules.brief(from: kept, draft: draft, evidence: evidence, now: now) != nil
        let extra = judgeAll ? dropped.map(\.point).filter { !(PersonReadRules.moments(of: $0, in: draft, table: table) ?? []).isEmpty } : []
        let asked = (enough || judgeAll ? kept : []) + extra
        if !asked.isEmpty {
            let judgeUser = PersonReadPrompt.judgeUser(asked, draft: draft, table: table)
            let verdict = try await llm.json(system: PersonReadPrompt.judgeSystem, user: judgeUser, schema: PersonReadPrompt.judgeSchema, effort: .medium,
                                             purpose: .coach, as: PersonReadPrompt.JudgeOutput.self)
            result.requests = 2
            result.judgeCharacters = PersonReadPrompt.judgeSystem.count + judgeUser.count
            let answers = Dictionary(verdict.points.map { ($0.id.uppercased().trimmingCharacters(in: .whitespaces), $0) }, uniquingKeysWith: { a, _ in a })
            func yes(_ p: PersonReadDraft.Point) -> PersonReadDrop.Reason? {
                guard let a = answers[p.id] else { return .noAnswer }
                // A question with no answer is a yes: the judge is strict, and so is its reader.
                var said: [PersonReadQuestion] = []
                if a.platitude != false { said.append(.platitude) }
                if a.echo != false { said.append(.echo) }
                if a.subject != false { said.append(.subject) }
                if a.beyond != false { said.append(.beyond) }
                if p.section?.isAdvice == true, a.pressure != false { said.append(.pressure) }
                return said.isEmpty ? nil : .judge(said)
            }
            var passed: [PersonReadDraft.Point] = []
            for p in kept {
                if let reason = yes(p) { dropped.append(PersonReadDrop(point: p, reason: reason)) } else { passed.append(p) }
            }
            let after = PersonReadRules.withoutOrphans(passed)
            kept = after.kept
            dropped += after.dropped
            // The trial's second view: what the judge said of a point that code had dropped.
            for p in extra {
                if let reason = yes(p), let i = dropped.firstIndex(where: { $0.point.id == p.id }) { dropped[i].alsoJudge = reason }
            }
        }
        result.kept = kept
        result.dropped = dropped.sorted { a, b in
            (draft.points.firstIndex { $0.id == a.point.id } ?? 0) < (draft.points.firstIndex { $0.id == b.point.id } ?? 0)
        }
        result.brief = PersonReadRules.brief(from: kept, draft: draft, evidence: evidence, now: now)
        return result
    }
}

extension PersonReadWriter {
    /// The coach's model for the read, with no key: the model of Settings > AI, as the coach's reviews use it.
    /// Nil when the provider has no model chosen.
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
