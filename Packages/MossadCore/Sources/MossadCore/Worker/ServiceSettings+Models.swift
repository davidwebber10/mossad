import Foundation

/// The model of each kind of work, for the app and a worker alike: every place that sends a request asks here for
/// its job, so a new job or a new step is one line in `ModelJob` and nothing in the callers.
extension ServiceSettings {
    /// A model's name and service with no key: for an estimate.
    public typealias ModelPlan = (name: String, service: UsageEvent.Service)

    /// The owner's choices as saved.
    public var models: ModelChoices {
        ModelChoices(notes: aiModel, coach: aiModelCoach, people: aiModelPeople, chat: aiModelChat, small: aiModelSmall)
    }

    /// The model id of a job's requests; "" when the provider waits for a choice.
    public func model(for job: ModelJob) -> String { job.resolved(provider: aiProvider, choices: models) }

    /// The model id of one small step.
    public func model(for step: ModelJob.SmallStep) -> String { ModelJob.small(step, provider: aiProvider, choices: models) }

    /// The model id of a question during a call.
    public var liveChatModelID: String { ModelJob.liveChat(provider: aiProvider, choices: models) }

    public func plan(for job: ModelJob) -> ModelPlan? { plan(model(for: job)) }

    public func plan(for step: ModelJob.SmallStep) -> ModelPlan? { plan(model(for: step)) }

    private func plan(_ id: String) -> ModelPlan? {
        id.isEmpty ? nil : (id, aiProvider.usageService)
    }

    /// The model of a job, or nil without the provider's key (or without a picked OpenRouter or local server model).
    public func languageModel(for job: ModelJob, key: (APIKey) -> String?, usage: UsageLog?) -> (any LanguageModel)? {
        make(model(for: job), key: key, usage: usage)
    }

    public func languageModel(for step: ModelJob.SmallStep, key: (APIKey) -> String?, usage: UsageLog?) -> (any LanguageModel)? {
        make(model(for: step), key: key, usage: usage)
    }

    public func liveChatModel(key: (APIKey) -> String?, usage: UsageLog?) -> (any LanguageModel)? {
        make(liveChatModelID, key: key, usage: usage)
    }

    private func make(_ id: String, key: (APIKey) -> String?, usage: UsageLog?) -> (any LanguageModel)? {
        let apiKey = aiProvider.key.flatMap { key($0) }
        // A blank key is no key.
        guard apiKey?.nonBlank != nil || !aiProvider.requiresKey, !id.isEmpty else { return nil }
        return aiProvider.model(id, apiKey: apiKey, usage: usage, serverURL: localServerBase)
    }

    /// The two models of the steps about people (`PeopleSteps`): the habit pass and small talk on their small step's
    /// model, and the reads and the archetype on the People model.
    public func peopleModels(key: (APIKey) -> String?, usage: UsageLog?) -> (persona: PeopleSteps.Model?, read: PeopleSteps.Model?) {
        func made(_ plan: ModelPlan?) -> PeopleSteps.Model? {
            guard let plan, let llm = make(plan.name, key: key, usage: usage) else { return nil }
            return (llm, plan.name, plan.service)
        }
        return (made(plan(for: .habits)), made(plan(for: .people)))
    }
}
