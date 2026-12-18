import Foundation

/// The kinds of work the owner picks a model for, in the order of Settings > AI > Models. One provider and one key
/// serve all of them; only the model differs.
public enum ModelJob: String, CaseIterable, Sendable, Identifiable {
    /// The summary, the title, the tags, the Gemini notes step, and every request no other job names.
    case notes
    /// The coach's review of a call, the findings, the coach emails, and the owner's own read.
    case coach
    /// The read of a person and the archetype.
    case people
    /// The app's chat, the chat of a call, and the quick panel.
    case chat
    /// The short requests around a call: see `SmallStep`.
    case small

    public var id: String { rawValue }

    /// The settings key of the job's model. Notes keeps the key of before the jobs.
    public var key: String {
        switch self {
        case .notes: "aiModel"
        case .coach: "aiModelCoach"
        case .people: "aiModelPeople"
        case .chat: "aiModelChat"
        case .small: "aiModelSmall"
        }
    }

    /// The rows a provider shows: Apple has one model, so there is nothing to choose for the other jobs.
    public static func rows(for provider: AIProvider) -> [ModelJob] {
        provider == .apple ? [.notes] : allCases
    }

    /// The requests of the Small jobs row. With no model chosen for the row, each keeps the model it had before
    /// the jobs; a chosen model runs them all.
    public enum SmallStep: CaseIterable, Sendable {
        /// The habit pass of a call, the habit sentences, and small talk.
        case habits
        /// The provisional title during a call.
        case liveTitle
        /// The fold of a long live transcript.
        case liveSummary
        /// The check that a point was raised, during the call.
        case livePoints
        /// The points' check after the call.
        case nextTime
        /// The owner's promises in a call.
        case commitments
    }
}

/// The owner's model for each job, as saved in the settings: "" is the default of the job's row.
public struct ModelChoices: Equatable, Sendable {
    public var notes: String
    public var coach: String
    public var people: String
    public var chat: String
    public var small: String

    public init(notes: String = "", coach: String = "", people: String = "", chat: String = "", small: String = "") {
        self.notes = notes
        self.coach = coach
        self.people = people
        self.chat = chat
        self.small = small
    }

    public subscript(job: ModelJob) -> String {
        get {
            switch job {
            case .notes: notes
            case .coach: coach
            case .people: people
            case .chat: chat
            case .small: small
            }
        }
        set {
            switch job {
            case .notes: notes = newValue
            case .coach: coach = newValue
            case .people: people = newValue
            case .chat: chat = newValue
            case .small: small = newValue
            }
        }
    }

    public static func read(_ d: UserDefaults) -> ModelChoices {
        var c = ModelChoices()
        for job in ModelJob.allCases { c[job] = d.string(forKey: job.key) ?? "" }
        return c
    }

    /// The provider changed: a model of the provider before is no model of the new one.
    public static func clear(in d: UserDefaults) {
        for job in ModelJob.allCases { d.set("", forKey: job.key) }
    }
}

extension AIProvider {
    /// Whether this provider can run a saved model. An alias must be one of its own. Anthropic and OpenAI offer
    /// their list in the picker, so an id must have their form and, once the list was read, be in it; a list
    /// that was never read rules nothing out. OpenRouter and a local server take what the owner typed.
    func takes(_ id: String, known: [String]?) -> Bool {
        if LatestModel.isAlias(id) { return LatestModel.aliases(for: self).contains { $0.id == id } }
        switch self {
        case .anthropic: return id.hasPrefix("claude-") && known?.contains(id) != false
        case .openai: return id.hasPrefix("gpt-") && known?.contains(id) != false
        case .openrouter, .localServer: return true
        case .apple: return id == AppleModelInfo.id
        }
    }

    /// The service that the usage log and the prices name for this provider's requests.
    public var usageService: UsageEvent.Service {
        switch self {
        case .anthropic: .claude
        case .openai: .openai
        case .openrouter: .openrouter
        case .localServer, .apple: .local
        }
    }
}

extension ModelJob {
    /// The owner's choice for the job when the provider can run it, else "" (the row's default): a value left
    /// from another provider or a model the provider no longer lists is never sent and is no error.
    public func choice(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        let saved = choices[self]
        return !saved.isEmpty && provider.takes(saved, known: cache.known(provider)) ? saved : ""
    }

    /// What the job asks the provider for: its choice, else the default of its row. It can be an alias, or ""
    /// for the provider's own default.
    public func selection(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        let own = choice(provider: provider, choices: choices, cache: cache)
        if !own.isEmpty || self == .notes { return own }
        if self == .people, provider == .anthropic { return Self.peopleDefault }
        return ModelJob.notes.choice(provider: provider, choices: choices, cache: cache)
    }

    /// The default of People on Anthropic: the read is rare and insight is its whole point.
    static let peopleDefault = "latest:fable"

    /// The model id of the job's requests; "" when the provider waits for a choice (OpenRouter, a local server).
    /// For Small jobs with no model chosen this is the Notes model: ask `small(_:provider:choices:cache:)` for a step.
    public func resolved(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        provider.resolvedModel(selection(provider: provider, choices: choices, cache: cache), cache: cache)
    }

    /// The one model the row runs now, for its words: nil while Small jobs is automatic (each step has its own)
    /// and while the provider has no model chosen.
    public func shown(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String? {
        if self == .small, choice(provider: provider, choices: choices, cache: cache).isEmpty { return nil }
        return resolved(provider: provider, choices: choices, cache: cache).nonBlank
    }

    /// The model id of one small step: the chosen Small jobs model, else the step's own rule of before the jobs.
    public static func small(_ step: SmallStep, provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        let own = ModelJob.small.choice(provider: provider, choices: choices, cache: cache)
        if !own.isEmpty { return provider.resolvedModel(own, cache: cache) }
        let notes = ModelJob.notes.resolved(provider: provider, choices: choices, cache: cache)
        switch step {
        case .habits: return provider == .anthropic ? PersonaExtractor.anthropicModel : notes
        case .liveTitle: return provider.smallModel ?? notes
        case .liveSummary: return provider.smallModel ?? liveChat(provider: provider, choices: choices, cache: cache)
        case .livePoints: return liveChat(provider: provider, choices: choices, cache: cache)
        case .nextTime, .commitments: return notes
        }
    }

    /// The model id of a question during a call: the Chat model, with the provider's step-down on top, since the
    /// answer must come in seconds.
    public static func liveChat(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        provider.resolvedModel(provider.liveChatModel(ModelJob.chat.selection(provider: provider, choices: choices, cache: cache)), cache: cache)
    }
}
