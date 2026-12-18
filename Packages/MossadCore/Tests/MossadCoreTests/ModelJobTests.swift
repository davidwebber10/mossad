import XCTest
@testable import MossadCore

final class ModelJobTests: XCTestCase {
    private func cache(_ lists: [AIProvider: [String]] = [:]) throws -> LatestModelCache {
        let cache = LatestModelCache(defaults: try MadeUpSuite(self).defaults)
        for (provider, ids) in lists { cache.update(provider, models: ids.map { ModelInfo(id: $0, name: $0) }) }
        return cache
    }

    private let claude = ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]

    // MARK: The rows

    func testEachJobHasItsOwnSettingsKeyAndNotesKeepsTheKeyOfBefore() {
        XCTAssertEqual(ModelJob.allCases, [.notes, .coach, .people, .chat, .small])
        XCTAssertEqual(ModelJob.allCases.map(\.key), ["aiModel", "aiModelCoach", "aiModelPeople", "aiModelChat", "aiModelSmall"])
        XCTAssertEqual(ModelJob.allCases.map(\.title), ["Notes", "Coach", "People", "Chat", "Small jobs"])
    }

    func testTheChoicesAreReadFromTheSettings() throws {
        let d = try MadeUpSuite(self).defaults
        XCTAssertEqual(ModelChoices.read(d), ModelChoices())
        d.set("claude-sonnet-5-5", forKey: "aiModel")
        d.set("latest:opus", forKey: "aiModelCoach")
        d.set("claude-fable-5-2", forKey: "aiModelPeople")
        d.set("latest:sonnet", forKey: "aiModelChat")
        d.set("claude-haiku-5-5", forKey: "aiModelSmall")
        let c = ModelChoices.read(d)
        XCTAssertEqual(ModelJob.allCases.map { c[$0] }, ["claude-sonnet-5-5", "latest:opus", "claude-fable-5-2", "latest:sonnet", "claude-haiku-5-5"])
    }

    func testAChangeOfProviderClearsEveryModel() throws {
        let d = try MadeUpSuite(self).defaults
        for job in ModelJob.allCases { d.set("claude-sonnet-5-5", forKey: job.key) }
        d.set("anthropic", forKey: "aiProvider")
        ModelChoices.clear(in: d)
        XCTAssertEqual(ModelChoices.read(d), ModelChoices())
        XCTAssertEqual(d.string(forKey: "aiProvider"), "anthropic", "only the models go")
    }

    // MARK: The defaults

    func testWithNothingChosenEachJobHasTheDefaultOfItsRow() throws {
        let none = ModelChoices(), cache = try cache()
        XCTAssertEqual(ModelJob.notes.resolved(provider: .anthropic, choices: none, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .anthropic, choices: none, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.people.resolved(provider: .anthropic, choices: none, cache: cache), "claude-fable-5-2")
        XCTAssertEqual(ModelJob.chat.resolved(provider: .anthropic, choices: none, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.notes.resolved(provider: .openai, choices: none, cache: cache), "gpt-6.1-sol")
        XCTAssertEqual(ModelJob.people.resolved(provider: .openai, choices: none, cache: cache), "gpt-6.1-sol", "Fable is Anthropic's alone")
    }

    func testCoachPeopleAndChatFollowTheNotesModelUntilTheyHaveTheirOwn() throws {
        var c = ModelChoices(notes: "claude-sonnet-5-5")
        let cache = try cache()
        XCTAssertEqual(ModelJob.coach.resolved(provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5")
        XCTAssertEqual(ModelJob.chat.resolved(provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5")
        XCTAssertEqual(ModelJob.people.resolved(provider: .anthropic, choices: c, cache: cache), "claude-fable-5-2", "People has its own default on Anthropic")
        c = ModelChoices(notes: "gpt-5.5")
        XCTAssertEqual(ModelJob.people.resolved(provider: .openai, choices: c, cache: cache), "gpt-5.5")
        XCTAssertEqual(ModelJob.people.resolved(provider: .localServer, choices: ModelChoices(notes: "llama-made-up"), cache: cache), "llama-made-up")
        c = ModelChoices(notes: "claude-sonnet-5-5", coach: "claude-opus-5-5", people: "claude-opus-5-5", chat: "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.notes.resolved(provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .anthropic, choices: c, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.people.resolved(provider: .anthropic, choices: c, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.chat.resolved(provider: .anthropic, choices: c, cache: cache), "claude-haiku-5-5")
    }

    func testTheFirstChoiceOfARowNamesItsDefaultInWords() {
        XCTAssertNil(ModelJob.notes.defaultLabel(provider: .anthropic), "the Notes row has no default choice: its picker is the one of before")
        XCTAssertEqual(ModelJob.coach.defaultLabel(provider: .anthropic), "Same as Notes")
        XCTAssertEqual(ModelJob.chat.defaultLabel(provider: .openai), "Same as Notes")
        XCTAssertEqual(ModelJob.people.defaultLabel(provider: .anthropic), "Fable Latest (default)")
        XCTAssertEqual(ModelJob.people.defaultLabel(provider: .openai), "Same as Notes")
        XCTAssertEqual(ModelJob.small.defaultLabel(provider: .anthropic), "Automatic")
    }

    // MARK: Aliases and ids the provider does not know

    func testAnAliasWorksInEveryRow() throws {
        let cache = try cache([.anthropic: ["claude-fable-5-3", "claude-opus-5-5", "claude-sonnet-5-6", "claude-haiku-5-5"]])
        for job in ModelJob.allCases {
            var c = ModelChoices()
            c[job] = "latest:sonnet"
            XCTAssertEqual(job.resolved(provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-6", "\(job)")
        }
        XCTAssertEqual(ModelJob.people.resolved(provider: .anthropic, choices: ModelChoices(), cache: cache), "claude-fable-5-3", "the default follows the newest Fable")
    }

    func testAnIdTheProvidersListDoesNotKnowIsTheDefault() throws {
        let cache = try cache([.anthropic: claude])
        for job in ModelJob.allCases where job != .small {
            var c = ModelChoices()
            c[job] = "claude-made-up-9"
            XCTAssertEqual(job.choice(provider: .anthropic, choices: c, cache: cache), "", "\(job)")
            XCTAssertEqual(job.resolved(provider: .anthropic, choices: c, cache: cache),
                           job.resolved(provider: .anthropic, choices: ModelChoices(), cache: cache), "\(job)")
        }
        let c = ModelChoices(notes: "claude-sonnet-5-5", coach: "claude-made-up-9")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5", "the default of Coach is the Notes model")
    }

    func testAModelOfAnotherProviderIsTheDefault() throws {
        let cache = try cache()
        let c = ModelChoices(notes: "gpt-6.1-sol", coach: "latest:gpt", people: "apple-on-device", chat: "gpt-5.5")
        for job in ModelJob.allCases where job != .small {
            XCTAssertEqual(job.choice(provider: .anthropic, choices: c, cache: cache), "", "\(job)")
        }
        XCTAssertEqual(ModelJob.notes.resolved(provider: .anthropic, choices: c, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.notes.resolved(provider: .openai, choices: ModelChoices(notes: "claude-opus-5-5"), cache: cache), "gpt-6.1-sol")
        XCTAssertEqual(ModelJob.notes.resolved(provider: .apple, choices: ModelChoices(notes: "claude-opus-5-5"), cache: cache), AppleModelInfo.id)
    }

    /// Unknown is not false: before the provider's list was read, an id of the provider's own form is kept.
    func testAnIdIsKeptWhileTheListIsNotKnown() throws {
        let cache = try cache()
        XCTAssertNil(cache.known(.anthropic))
        XCTAssertEqual(ModelJob.notes.resolved(provider: .anthropic, choices: ModelChoices(notes: "claude-opus-5"), cache: cache), "claude-opus-5")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .openai, choices: ModelChoices(coach: "gpt-5.5"), cache: cache), "gpt-5.5")
    }

    func testOpenRouterAndALocalServerTakeAnyIdSinceTheOwnerTypesIt() throws {
        let cache = try cache([.openrouter: ["acme/x"], .localServer: ["llama-made-up"]])
        XCTAssertNil(cache.known(.openrouter), "a list of hundreds of ids that is no rule is not kept")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .openrouter, choices: ModelChoices(coach: "acme/y"), cache: cache), "acme/y")
        XCTAssertEqual(ModelJob.chat.resolved(provider: .localServer, choices: ModelChoices(chat: "qwen-made-up"), cache: cache), "qwen-made-up")
        XCTAssertEqual(ModelJob.coach.resolved(provider: .openrouter, choices: ModelChoices(), cache: cache), "", "OpenRouter waits for a choice, as before")
    }

    func testTheKnownListIsKeptAcrossARestart() throws {
        let d = try MadeUpSuite(self).defaults
        let cache = LatestModelCache(defaults: d)
        cache.update(.anthropic, models: claude.map { ModelInfo(id: $0, name: $0) })
        XCTAssertEqual(cache.known(.anthropic), claude)
        cache.update(.anthropic, models: [])
        XCTAssertEqual(cache.known(.anthropic), claude, "a list that did not come keeps what is known")
        cache.waitForSaves()
        XCTAssertEqual(LatestModelCache(defaults: d).known(.anthropic), claude)
    }

    // MARK: Small jobs

    func testSmallJobsAreAutomaticUntilAModelIsChosen() throws {
        let cache = try cache()
        let c = ModelChoices(notes: "claude-opus-5-5")
        XCTAssertEqual(ModelJob.small(.habits, provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5", "the persona step's own rule")
        XCTAssertEqual(ModelJob.small(.liveTitle, provider: .anthropic, choices: c, cache: cache), "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.small(.liveSummary, provider: .anthropic, choices: c, cache: cache), "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.small(.livePoints, provider: .anthropic, choices: c, cache: cache), "claude-sonnet-5-5", "the live chat's model")
        XCTAssertEqual(ModelJob.small(.nextTime, provider: .anthropic, choices: c, cache: cache), "claude-opus-5-5")
        XCTAssertEqual(ModelJob.small(.commitments, provider: .anthropic, choices: c, cache: cache), "claude-opus-5-5")
        let gpt = ModelChoices(notes: "gpt-5.5")
        for step in ModelJob.SmallStep.allCases {
            XCTAssertEqual(ModelJob.small(step, provider: .openai, choices: gpt, cache: cache), "gpt-5.5", "\(step)")
        }
    }

    func testAChosenSmallModelRunsEverySmallStep() throws {
        let cache = try cache()
        let c = ModelChoices(notes: "claude-opus-5-5", small: "latest:haiku")
        for step in ModelJob.SmallStep.allCases {
            XCTAssertEqual(ModelJob.small(step, provider: .anthropic, choices: c, cache: cache), "claude-haiku-5-5", "\(step)")
        }
        let wrong = ModelChoices(notes: "claude-opus-5-5", small: "gpt-5.5")
        XCTAssertEqual(ModelJob.small(.habits, provider: .anthropic, choices: wrong, cache: cache), "claude-sonnet-5-5", "a model of another provider is automatic")
        XCTAssertEqual(ModelJob.small.choice(provider: .anthropic, choices: wrong, cache: cache), "")
    }

    /// The row's own answer, for the words of the row: with nothing chosen there is no one model.
    func testTheSmallRowHasNoOneModelWhileItIsAutomatic() throws {
        let cache = try cache()
        XCTAssertNil(ModelJob.small.shown(provider: .anthropic, choices: ModelChoices(), cache: cache))
        XCTAssertEqual(ModelJob.small.shown(provider: .anthropic, choices: ModelChoices(small: "claude-haiku-5-5"), cache: cache), "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.coach.shown(provider: .anthropic, choices: ModelChoices(), cache: cache), "claude-opus-5-5")
        XCTAssertNil(ModelJob.coach.shown(provider: .openrouter, choices: ModelChoices(), cache: cache), "no model is chosen yet")
    }

    // MARK: The live chat

    func testTheLiveChatStepsDownFromTheChatModel() throws {
        let cache = try cache()
        XCTAssertEqual(ModelJob.liveChat(provider: .anthropic, choices: ModelChoices(), cache: cache), "claude-sonnet-5-5")
        XCTAssertEqual(ModelJob.liveChat(provider: .anthropic, choices: ModelChoices(notes: "claude-haiku-5-5"), cache: cache), "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.liveChat(provider: .anthropic, choices: ModelChoices(notes: "claude-haiku-5-5", chat: "latest:fable"), cache: cache), "claude-sonnet-5-5")
        XCTAssertEqual(ModelJob.liveChat(provider: .anthropic, choices: ModelChoices(chat: "latest:haiku"), cache: cache), "claude-haiku-5-5")
        XCTAssertEqual(ModelJob.liveChat(provider: .openai, choices: ModelChoices(notes: "gpt-5.5", chat: "gpt-6-astra"), cache: cache), "gpt-6-astra")
        XCTAssertEqual(ModelJob.small(.livePoints, provider: .anthropic, choices: ModelChoices(chat: "claude-haiku-5-5"), cache: cache), "claude-haiku-5-5",
                       "the points' check asks the live chat's model")
        XCTAssertEqual(ModelJob.small(.liveSummary, provider: .openai, choices: ModelChoices(notes: "gpt-5.5", chat: "gpt-6-astra"), cache: cache), "gpt-6-astra")
    }
}
