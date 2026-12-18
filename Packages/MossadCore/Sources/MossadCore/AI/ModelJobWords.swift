import Foundation

/// How much model a job needs. A level and not a model's name, so it holds for every provider.
public enum ModelLevel: Int, CaseIterable, Comparable, Sendable {
    case fast, balanced, smartest

    /// The level of a rated model, from the one rating the app has (`Rating.model`). Nil when the rating has no
    /// quality star, or says slow and small (Apple's on-device model): then nothing is marked and nothing warned.
    public init?(_ rating: Rating?) {
        guard let quality = rating?.stars["Quality"] else { return nil }
        if quality >= 5 { self = .smartest }
        else if quality == 4 { self = .balanced }
        else if rating?.stars["Speed"] ?? 0 >= 4 { self = .fast }
        else { return nil }
    }

    public static func < (a: ModelLevel, b: ModelLevel) -> Bool { a.rawValue < b.rawValue }

    public var words: String {
        switch self {
        case .fast: "a fast model"
        case .balanced: "a balanced model"
        case .smartest: "the smartest model"
        }
    }
}

/// The words of each row of Settings > AI > Models, so the owner can choose with the facts: what the job is, how
/// often it runs, and how much model it needs. One place for them.
extension ModelJob {
    public var title: String {
        switch self {
        case .notes: "Notes"
        case .coach: "Coach"
        case .people: "People"
        case .chat: "Chat"
        case .small: "Small jobs"
        }
    }

    public var what: String {
        switch self {
        case .notes: "Writes the summary, the action items, and the title of each call."
        case .coach: "Reviews how you did in each call, and writes your findings and your weekly review."
        case .people: "Works out how each person thinks, from all your calls with them."
        case .chat: "Answers your questions about your meetings."
        case .small: "Short checks around each call: habits, small talk, tasks, and your points."
        }
    }

    /// When it runs, so the cost is clear without a number.
    public var howOften: String {
        switch self {
        case .notes: "Runs once for each call."
        case .coach: "Runs once for each call, and once for each coach email."
        case .people: "Runs once for each person, then again after a few more calls with them."
        case .chat: "Runs each time you ask."
        case .small: "Runs several short requests for each call."
        }
    }

    public var recommended: ModelLevel {
        switch self {
        case .coach, .people: .smartest
        case .notes, .chat: .balanced
        case .small: .fast
        }
    }

    var reason: String {
        switch self {
        case .notes: "Good summaries at a fair price for every call."
        case .coach: "Advice is only as good as the model that reads the call."
        case .people: "Insight is the whole point here, and it runs rarely."
        case .chat: "Good answers that come fast."
        case .small: "Simple work that runs often. A fast model is enough."
        }
    }

    public var recommendation: String { "Recommended: \(recommended.words). \(reason)" }

    /// The picker's first choice, which names the row's default in words. Nil for Notes, whose picker is the one of
    /// before the jobs.
    public func defaultLabel(provider: AIProvider) -> String? {
        switch self {
        case .notes: nil
        case .people where provider == .anthropic: "Fable Latest (default)"
        case .coach, .people, .chat: "Same as Notes"
        case .small: "Automatic"
        }
    }

    /// A model of the row's level carries "Recommended" in the picker. A model with no rating never does.
    public func recommends(_ rating: Rating?) -> Bool {
        ModelLevel(rating) == recommended
    }

    /// What the owner gives up with a model under the row's level.
    private var below: String? {
        switch self {
        case .notes: "A fast model can miss a decision or an action item."
        case .coach: "A faster model gives more general advice."
        case .people: "A faster model gives a more general read."
        case .chat: "A fast model can miss detail in a long meeting."
        case .small: nil
        }
    }

    static let moreThanNeeded = "More than this needs. It will cost more for the same result."

    /// The one line about the chosen model: under the row's level, or two levels over it. Nil when it fits, is one
    /// level over (the owner's choice), or has no rating.
    public func note(chosen rating: Rating?) -> String? {
        guard let level = ModelLevel(rating) else { return nil }
        if level < recommended { return below }
        return level.rawValue - recommended.rawValue >= 2 ? Self.moreThanNeeded : nil
    }

    /// The line that also shows on the row, so the owner need not open the help to learn that a choice hurts: only
    /// for a fast model on a job that needs more.
    public func rowWarning(chosen rating: Rating?) -> String? {
        ModelLevel(rating) == .fast && recommended > .fast ? below : nil
    }

    /// The row's help, top to bottom: what it does, how often it runs, the level with its reason, and the line
    /// about the chosen model when there is one.
    public func help(chosen rating: Rating?) -> [String] {
        [what, howOften, recommendation] + [note(chosen: rating)].compactMap { $0 }
    }

    /// What VoiceOver reads for the row's help button.
    public var helpLabel: String { "About the \(title) model" }
    /// What VoiceOver says for the row's menu, and for the field where the model is typed (OpenRouter).
    public var fieldLabel: String { "\(title) model" }
    /// The button beside a typed model that lists the provider's models.
    public var menuLabel: String { "Choose the \(title) model" }
}

extension ModelJob {
    /// One line for `app_status`: the model each kind of work runs now, by id. A row that waits for a choice says
    /// "not chosen", and Small jobs with no model says "automatic" (each step has its own). A saved model of another
    /// provider is never named, as it is never sent.
    public static func status(provider: AIProvider, choices: ModelChoices, cache: LatestModelCache = .shared) -> String {
        "Models: " + rows(for: provider).map { job in
            let id = job.shown(provider: provider, choices: choices, cache: cache)
            let small = job == .small && job.choice(provider: provider, choices: choices, cache: cache).isEmpty
            return "\(job.title) \(id ?? (small ? "automatic" : "not chosen"))"
        }.joined(separator: ", ")
    }
}
