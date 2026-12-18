import MossadCore
import SwiftUI

/// Settings › AI › Models: one row for each kind of work (`ModelJob`), so the owner can use a smarter model where
/// it matters and a faster one elsewhere. A row is its title and its menu; what the job is, how often it runs, and
/// the level of model it needs are behind the row's (?) button. The words are `ModelJob`'s.
struct ModelRows: View {
    @EnvironmentObject var controller: AppController
    /// The provider's list, read once by the page for every menu of the group.
    let models: [ModelInfo]

    var body: some View {
        let provider = controller.aiProvider
        ForEach(ModelJob.rows(for: provider)) { job in
            ModelRow(job: job, provider: provider, models: models)
        }
    }
}

private struct ModelRow: View {
    @EnvironmentObject var controller: AppController
    let job: ModelJob
    let provider: AIProvider
    let models: [ModelInfo]

    var body: some View {
        // Read here so a change of a "Latest" model draws the row again.
        let _ = controller.modelsVersion
        let rating = controller.rating(of: job)
        ChoiceRow(title: job.title) {
            HStack(spacing: Space.s) {
                ModelPicker(provider: provider, model: Binding(get: { controller[model: job] }, set: { controller[model: job] = $0 }), job: job, provided: models)
                HelpButton(label: job.helpLabel, spoken: job.help(chosen: rating).joined(separator: " ")) { ModelHelp(job: job, rating: rating) }
            }
        } below: {
            // The one line the owner must not have to open the help for: this choice hurts the result.
            if let warning = job.rowWarning(chosen: rating) {
                Text(warning).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // The rows of Settings › Coach that name a price follow the models at once.
        .onChange(of: controller[model: job]) { _, _ in controller.peopleModelsChanged() }
    }
}

/// The help of a row, top to bottom: what the job does, how often it runs, the level it needs with the reason, the
/// line about the chosen model when it is under or far over that level, and the chosen model's rating.
private struct ModelHelp: View {
    let job: ModelJob
    let rating: Rating?

    var body: some View {
        let lines = job.help(chosen: rating)
        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(.system(size: Rhythm.secondarySize, weight: index == 2 ? .medium : .regular))
                    .foregroundStyle(index == 0 || index == 2 ? Palette.ink : Palette.secondary)
                    .cssLineHeight(1.5, size: Rhythm.secondarySize)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let rating, !rating.stars.isEmpty {
                RatingView(rating: rating, aspects: Rating.modelAspects).padding(.top, Rhythm.pairGap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension AppController {
    /// The owner's model for each job, as the rows show them.
    var modelChoices: ModelChoices {
        ModelChoices(notes: aiModel, coach: aiModelCoach, people: aiModelPeople, chat: aiModelChat, small: aiModelSmall)
    }

    /// The rating of the model a job runs now. Nil while Small jobs is automatic (each step has its own model), with
    /// no model chosen, and for a model the app cannot rate.
    func rating(of job: ModelJob) -> Rating? {
        guard let id = job.shown(provider: aiProvider, choices: modelChoices) else { return nil }
        return Rating.model(id, provider: aiProvider) ?? (aiProvider == .openrouter && job == .notes ? openRouterRating : nil)
    }

    /// When the provider's list must be read again: the provider, whether its key is there, and for a local server
    /// its address and each check of it.
    func modelListKey(_ provider: AIProvider) -> String {
        "\(provider.rawValue)-\(provider.key.map(hasKey) ?? false)-\(provider == .localServer ? "\(localServerURL)-\(localServerChecks)" : "")"
    }

    /// The provider's own list of models, for the model menus. The list read here is as new as any, so the
    /// "Latest" choices and the known models follow it at once.
    func modelList(_ provider: AIProvider) async -> [ModelInfo] {
        let key = provider.key.flatMap { keychain.get($0) }
        let fetched = (try? await ModelCatalog.fetch(provider, apiKey: key, serverURL: localServerBase)) ?? []
        guard aiProvider == provider else { return fetched }
        // A local server's models are all its own: the first one serves until the owner picks.
        if provider == .localServer, aiModel.isEmpty, let first = fetched.first { aiModel = first.id }
        let notes = services.model(for: .notes)
        if LatestModelCache.shared.update(provider, models: fetched) {
            modelsVersion += 1
            if services.model(for: .notes) != notes { rebuildPipeline() }
            peopleModelsChanged()
        }
        if provider == .openrouter { openRouterRating = fetched.first { $0.id == aiModel }.flatMap { Rating.model($0, provider: .openrouter) } }
        return fetched
    }
}
