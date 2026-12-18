import AppKit
import MossadCore
import SwiftUI

/// Settings › AI: a group for each job, Transcription and Notes, with its provider and key; the model of each kind
/// of work (`ModelRows`); what an hour of meetings costs; and the commands that let other AI apps read the
/// meetings. The provider rows are the ones setup shows (`ProviderRows.swift`).
struct AISettings: View {
    @EnvironmentObject var controller: AppController
    @StateObject private var keys = KeyChecker()
    @State private var editingKey: APIKey?
    /// The provider's list of models, read once for every menu of the Models group, with the provider it is of.
    @State private var models = ProviderModels()

    var body: some View {
        LabelColumnStack {
            SettingsGroup(label: ProviderJob.transcription.title) {
                TranscriptionRows(keys: keys, ratings: true, edit: edit)
                if controller.liveTranscriptEnabled, controller.transcriptionProvider != .assemblyai {
                    KeyRow(keys: keys, key: .assemblyai, service: .assemblyai, detail: "For the live transcript.",
                           page: KeyCheck.Service.assemblyai.keysPage, edit: edit)
                }
            }
            SettingsGroup(label: ProviderJob.notes.title, footer: "Mossad keeps each key in the macOS Keychain and never shows it again.") {
                NotesRows(keys: keys, modelRow: false, edit: edit)
            }
            // One provider and one key; the model is chosen for each kind of work.
            SettingsGroup(label: "Models") {
                // After a change of the provider, none until its own list is read: never the provider before's.
                ModelRows(models: models.models(for: controller.aiProvider))
            }
            .task(id: controller.modelListKey(controller.aiProvider)) {
                let provider = controller.aiProvider
                if models.provider != provider { models = ProviderModels() }
                let list = await controller.modelList(provider)
                guard !Task.isCancelled else { return }
                models = ProviderModels(provider: provider, models: list)
            }
            // Every part that a provider bills with the choices as they are now: the live transcript and the coach
            // are in it while they are on.
            SettingsGroup(label: "Cost", footer: "An estimate from list prices, for one call of an hour. Each provider bills your own account. Chat, and the coach’s questions and briefs, are not in it.") {
                let cost = controller.hourCost
                ChoiceRow(title: "An hour of meetings", detail: [cost.detail, cost.emailDetail].compactMap { $0 }.joined(separator: " ")) {
                    // As tall as a control, so the line under it sits where it does in the other rows.
                    Text(cost.headline).font(.system(size: Rhythm.bodySize, weight: .medium)).monospacedDigit().foregroundStyle(Palette.ink)
                        .fixedSize()
                        .frame(height: 24)
                }
                .accessibilityElement(children: .combine)
            }
            SettingsGroup(label: "Other AI apps",
                          footer: "Read-only. Claude Code, Claude Desktop, and other MCP apps can search and read your meetings, the same way the Chat tab does. Mossad does not need to be open.") {
                MCPSetup()
            }
        }
        .sheet(item: $editingKey) { key in KeySheet(key: key) }
        // A check's result is for the key it tried, not for the one the sheet saved.
        .onChange(of: editingKey) { old, new in if new == nil, let old { keys.forget(old) } }
    }

    private func edit(_ key: APIKey) { editingKey = key }
}

/// The model menu for the AI provider, filled from the provider's own list. OpenRouter has hundreds of
/// models, so it gets a field to type in with a filtered menu beside it.
struct ModelPicker: View {
    @EnvironmentObject var controller: AppController
    let provider: AIProvider
    @Binding var model: String
    /// The row's job in Settings › AI › Models: the menu starts with the row's default in words and marks the models
    /// of the level the job recommends. Nil in setup, which has the one model menu of before.
    var job: ModelJob?
    /// The provider's list when the page read it once for all its menus; nil reads it here.
    var provided: [ModelInfo]?
    @State private var fetched = ProviderModels()

    private var models: [ModelInfo] { provided ?? fetched.models(for: provider) }

    /// The saved model when the provider can run it, else "": a model the provider does not know shows as the default.
    private var saved: String {
        let job = job ?? .notes
        var choices = ModelChoices()
        choices[job] = model
        return job.choice(provider: provider, choices: choices)
    }

    /// The first choice of a row with a default in words: "Same as Notes", "Fable Latest (default)", "Automatic".
    private var defaultLabel: String? { job?.defaultLabel(provider: provider) }

    private func mark(_ rating: Rating?) -> String { job?.recommends(rating) == true ? " · Recommended" : "" }

    /// "Claude Opus 5.5 · $$$", and "· Recommended" for a model of the row's level.
    private func label(_ m: ModelInfo) -> String {
        let r = Rating.model(m, provider: provider)
        return m.name + ((r?.price ?? 0) > 0 ? " · \(r?.dollars ?? "")" : "") + mark(r)
    }

    /// In a row with its help button beside the menu, the field is narrower, so both fit under the title.
    private var fieldWidth: CGFloat { job == nil ? 190 : 170 }

    /// What the closed menu of a row shows: the choice without the mark, and a "Latest" choice by its name alone, so
    /// the rows of the Models group keep one shape at the window's narrowest width. Nil: the choice's own label.
    private func closedLabel(_ current: String) -> String? {
        guard job != nil else { return nil }
        if current.isEmpty { return defaultLabel }
        if let alias = LatestModel.aliases(for: provider).first(where: { $0.id == current }) { return alias.name }
        guard let m = models.first(where: { $0.id == current }) else { return nil }
        let r = Rating.model(m, provider: provider)
        return m.name + ((r?.price ?? 0) > 0 ? " · \(r?.dollars ?? "")" : "")
    }

    /// "Opus Latest · Claude Opus 5.5": the model the alias asks for now.
    private func label(_ alias: LatestModel.Alias) -> String {
        let id = provider.resolvedModel(alias.id)
        let info = models.first { $0.id == id }
        return "\(alias.name) · \(info?.name ?? id)" + mark(Rating.model(info ?? ModelInfo(id: id, name: id), provider: provider))
    }

    var body: some View {
        let current = saved.isEmpty && defaultLabel == nil ? provider.defaultModel : saved
        Group {
            if provider == .openrouter {
                HStack(spacing: Space.s) {
                    // Named by its row, so five fields are not five times "Model" for VoiceOver.
                    TextField(job?.fieldLabel ?? "Model", text: $model, prompt: Text(defaultLabel ?? "provider/model"))
                        .textFieldStyle(SettingsFieldStyle(width: fieldWidth, monospaced: true))
                        .accessibilityLabel(job?.fieldLabel ?? "Model")
                    Menu {
                        let q = model.lowercased()
                        let matches = models.filter { q.isEmpty || $0.id.lowercased().contains(q) || $0.name.lowercased().contains(q) }
                        if let defaultLabel {
                            Button(defaultLabel) { model = "" }
                            Divider()
                        }
                        ForEach(Array((matches.isEmpty ? models : matches).prefix(60))) { m in
                            Button(label(m)) {
                                model = m.id
                                if job == nil || job == .notes { controller.openRouterRating = Rating.model(m, provider: .openrouter) }
                            }
                        }
                    } label: {
                        FillMenuLabel(text: "Choose")
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .disabled(models.isEmpty)
                    .accessibilityLabel(job?.menuLabel ?? "Choose a model")
                }
            } else if provider == .localServer, models.isEmpty, current.isEmpty, defaultLabel == nil {
                Text("Check the server for its models").font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary)
            } else {
                let known = models.contains { $0.id == current } || current.isEmpty || LatestModel.isAlias(current)
                let list = known ? models : [ModelInfo(id: current, name: current)] + models
                let fallback = current.isEmpty || LatestModel.isAlias(current) ? [] : [(current, current)]
                FillPicker(title: job?.fieldLabel ?? "Model", selection: Binding(get: { current }, set: { model = $0 }),
                           choices: list.isEmpty ? fallback : list.map { ($0.id, label($0)) },
                           leading: (defaultLabel.map { [("", $0)] } ?? []) + LatestModel.aliases(for: provider).map { ($0.id, label($0)) },
                           closedLabel: closedLabel(current))
            }
        }
        .task(id: provided == nil ? controller.modelListKey(provider) : "") {
            guard provided == nil else { return }
            let provider = provider
            if fetched.provider != provider { fetched = ProviderModels() }
            let list = await controller.modelList(provider)
            guard !Task.isCancelled else { return }
            fetched = ProviderModels(provider: provider, models: list)
        }
    }
}

/// The commands that connect other AI apps to Mossad's MCP server.
private struct MCPSetup: View {
    private var binary: String { DevHooks.shownBinary(Bundle.main.executablePath ?? "/Applications/Mossad.app/Contents/MacOS/Mossad") }
    /// This profile's server: today's `mossad` and `--mcp` for the first one, `--profile <id>` for another.
    @EnvironmentObject private var controller: AppController
    /// From the registry as it is now, so a rename shows at once.
    private var command: MCPCommand { MCPCommand(profile: controller.activeProfile, among: controller.profiles.registry.live) }
    private var claudeCode: String { command.claudeCode(binary: binary) }
    private var desktop: String { command.desktop(binary: binary) }

    var body: some View {
        row("Claude Code", "Run this once in Terminal:", claudeCode)
        row("Claude Desktop", "Add this inside \"mcpServers\" in claude_desktop_config.json:", desktop)
    }

    private func row(_ title: String, _ hint: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: Rhythm.bodySize, weight: .medium)).foregroundStyle(Palette.ink)
            Text(hint).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary).padding(.top, 2).padding(.bottom, 6)
            CopyField(text: text)
        }
        .padding(.vertical, 9)
    }
}
