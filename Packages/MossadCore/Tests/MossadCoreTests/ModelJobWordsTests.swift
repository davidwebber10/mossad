import XCTest
@testable import MossadCore

/// The words of each row of Settings > AI > Models, and the level of model each row recommends.
final class ModelJobWordsTests: XCTestCase {
    private func rating(_ id: String, _ provider: AIProvider = .anthropic) -> Rating? { Rating.model(id, provider: provider) }

    func testEachRowSaysWhatItIsAndHowOftenItRuns() {
        XCTAssertEqual(ModelJob.notes.what, "Writes the summary, the action items, and the title of each call.")
        XCTAssertEqual(ModelJob.coach.what, "Reviews how you did in each call, and writes your findings and your weekly review.")
        XCTAssertEqual(ModelJob.people.what, "Works out how each person thinks, from all your calls with them.")
        XCTAssertEqual(ModelJob.chat.what, "Answers your questions about your meetings.")
        XCTAssertEqual(ModelJob.small.what, "Short checks around each call: habits, small talk, tasks, and your points.")
        XCTAssertEqual(ModelJob.allCases.map(\.howOften), [
            "Runs once for each call.",
            "Runs once for each call, and once for each coach email.",
            "Runs once for each person, then again after a few more calls with them.",
            "Runs each time you ask.",
            "Runs several short requests for each call.",
        ])
    }

    func testEachRowRecommendsALevelWithAReason() {
        XCTAssertEqual(ModelJob.allCases.map(\.recommended), [.balanced, .smartest, .smartest, .balanced, .fast])
        XCTAssertEqual(ModelJob.people.recommendation, "Recommended: the smartest model. Insight is the whole point here, and it runs rarely.")
        XCTAssertEqual(ModelJob.coach.recommendation, "Recommended: the smartest model. Advice is only as good as the model that reads the call.")
        XCTAssertEqual(ModelJob.notes.recommendation, "Recommended: a balanced model. Good summaries at a fair price for every call.")
        XCTAssertEqual(ModelJob.chat.recommendation, "Recommended: a balanced model. Good answers that come fast.")
        XCTAssertEqual(ModelJob.small.recommendation, "Recommended: a fast model. Simple work that runs often. A fast model is enough.")
    }

    func testTheHelpReadsTopToBottom() {
        XCTAssertEqual(ModelJob.people.help(chosen: nil), [
            "Works out how each person thinks, from all your calls with them.",
            "Runs once for each person, then again after a few more calls with them.",
            "Recommended: the smartest model. Insight is the whole point here, and it runs rarely.",
        ])
        XCTAssertEqual(ModelJob.people.help(chosen: rating("claude-haiku-5-5")).last, "A faster model gives a more general read.")
        XCTAssertEqual(ModelJob.people.help(chosen: rating("claude-fable-5-2")).count, 3, "a model that fits adds no line")
        XCTAssertEqual(ModelJob.small.help(chosen: rating("claude-fable-5-2")).last, "More than this needs. It will cost more for the same result.")
        XCTAssertEqual(ModelJob.people.helpLabel, "About the People model")
        XCTAssertEqual(ModelJob.small.helpLabel, "About the Small jobs model")
    }

    // MARK: Levels

    func testALevelComesFromTheRatingOfTheModel() {
        XCTAssertEqual(ModelLevel(rating("claude-fable-5-2")), .smartest)
        XCTAssertEqual(ModelLevel(rating("claude-opus-5-5")), .smartest)
        XCTAssertEqual(ModelLevel(rating("claude-sonnet-5-5")), .balanced)
        XCTAssertEqual(ModelLevel(rating("claude-haiku-5-5")), .fast)
        XCTAssertEqual(ModelLevel(rating("gpt-6-astra", .openai)), .smartest)
        XCTAssertEqual(ModelLevel(rating("gpt-6.1-sol", .openai)), .balanced)
        XCTAssertEqual(ModelLevel(rating("gpt-6-luna", .openai)), .fast)
        XCTAssertEqual(ModelLevel(rating("gpt-5.4-nano", .openai)), .fast)
        XCTAssertEqual(ModelLevel(rating("anthropic/claude-opus-5.5", .openrouter)), .smartest)
    }

    func testAModelWithNoStarsHasNoLevel() {
        XCTAssertNil(ModelLevel(nil))
        XCTAssertNil(ModelLevel(rating("mystery-model", .openai)))
        XCTAssertNil(ModelLevel(rating("acme/x", .openrouter)))
        XCTAssertNil(ModelLevel(rating("llama-made-up", .localServer)), "a local model has no stars")
        XCTAssertNil(ModelLevel(rating(AppleModelInfo.id, .apple)), "slow and small is no level of the three")
        XCTAssertNil(ModelLevel(Rating(stars: [:], price: 3, basis: "")), "a price alone is no level")
    }

    // MARK: The mark in the picker

    func testTheModelsOfTheRowsLevelCarryRecommended() {
        for job in [ModelJob.people, .coach] {
            XCTAssertTrue(job.recommends(rating("claude-fable-5-2")), "\(job)")
            XCTAssertTrue(job.recommends(rating("claude-opus-5-5")), "\(job)")
            XCTAssertFalse(job.recommends(rating("claude-sonnet-5-5")), "\(job)")
            XCTAssertFalse(job.recommends(rating("claude-haiku-5-5")), "\(job)")
        }
        for job in [ModelJob.notes, .chat] {
            XCTAssertFalse(job.recommends(rating("claude-fable-5-2")), "\(job)")
            XCTAssertFalse(job.recommends(rating("claude-opus-5-5")), "\(job)")
            XCTAssertTrue(job.recommends(rating("claude-sonnet-5-5")), "\(job)")
            XCTAssertFalse(job.recommends(rating("claude-haiku-5-5")), "\(job)")
        }
        XCTAssertTrue(ModelJob.small.recommends(rating("claude-haiku-5-5")))
        XCTAssertFalse(ModelJob.small.recommends(rating("claude-sonnet-5-5")))
        XCTAssertFalse(ModelJob.small.recommends(rating("claude-opus-5-5")))
    }

    func testAModelWithNoRatingNeverCarriesTheMark() {
        for job in ModelJob.allCases {
            XCTAssertFalse(job.recommends(nil), "\(job)")
            XCTAssertFalse(job.recommends(rating("acme/x", .openrouter)), "\(job)")
            XCTAssertFalse(job.recommends(rating("llama-made-up", .localServer)), "\(job)")
            XCTAssertFalse(job.recommends(rating(AppleModelInfo.id, .apple)), "\(job)")
        }
    }

    // MARK: A model below or far above the level

    func testAModelBelowTheLevelSaysWhatTheOwnerGivesUp() {
        XCTAssertEqual(ModelJob.people.note(chosen: rating("claude-haiku-5-5")), "A faster model gives a more general read.")
        XCTAssertEqual(ModelJob.people.note(chosen: rating("claude-sonnet-5-5")), "A faster model gives a more general read.")
        XCTAssertEqual(ModelJob.coach.note(chosen: rating("claude-sonnet-5-5")), "A faster model gives more general advice.")
        XCTAssertEqual(ModelJob.notes.note(chosen: rating("claude-haiku-5-5")), "A fast model can miss a decision or an action item.")
        XCTAssertEqual(ModelJob.chat.note(chosen: rating("claude-haiku-5-5")), "A fast model can miss detail in a long meeting.")
    }

    func testAModelFarAboveTheLevelSaysItCostsMoreForTheSameResult() {
        XCTAssertEqual(ModelJob.small.note(chosen: rating("claude-fable-5-2")), "More than this needs. It will cost more for the same result.")
        XCTAssertEqual(ModelJob.small.note(chosen: rating("claude-opus-5-5")), "More than this needs. It will cost more for the same result.")
        XCTAssertNil(ModelJob.small.note(chosen: rating("claude-sonnet-5-5")), "one level above is the owner's choice")
        XCTAssertNil(ModelJob.notes.note(chosen: rating("claude-opus-5-5")))
        XCTAssertNil(ModelJob.chat.note(chosen: rating("claude-fable-5-2")))
    }

    func testAModelThatFitsOrHasNoRatingSaysNothing() {
        XCTAssertNil(ModelJob.people.note(chosen: rating("claude-fable-5-2")))
        XCTAssertNil(ModelJob.notes.note(chosen: rating("claude-sonnet-5-5")))
        XCTAssertNil(ModelJob.small.note(chosen: rating("claude-haiku-5-5")))
        for job in ModelJob.allCases {
            XCTAssertNil(job.note(chosen: nil), "\(job)")
            XCTAssertNil(job.note(chosen: rating("llama-made-up", .localServer)), "\(job)")
            XCTAssertNil(job.note(chosen: rating(AppleModelInfo.id, .apple)), "\(job)")
        }
    }

    /// The row itself says it only for a model clearly below: a fast model where more is recommended.
    func testOnlyAFastModelOnALargerJobWarnsOnTheRow() {
        XCTAssertEqual(ModelJob.people.rowWarning(chosen: rating("claude-haiku-5-5")), "A faster model gives a more general read.")
        XCTAssertEqual(ModelJob.coach.rowWarning(chosen: rating("claude-haiku-5-5")), "A faster model gives more general advice.")
        XCTAssertEqual(ModelJob.notes.rowWarning(chosen: rating("claude-haiku-5-5")), "A fast model can miss a decision or an action item.")
        XCTAssertNil(ModelJob.people.rowWarning(chosen: rating("claude-sonnet-5-5")), "one level below is in the help only")
        XCTAssertNil(ModelJob.small.rowWarning(chosen: rating("claude-fable-5-2")), "more than needed hurts nothing but the bill: the help says it")
        XCTAssertNil(ModelJob.small.rowWarning(chosen: rating("claude-haiku-5-5")))
        XCTAssertNil(ModelJob.people.rowWarning(chosen: nil))
    }

    func testNoRowNamesADollarAmount() {
        for job in ModelJob.allCases {
            let all = job.help(chosen: rating("claude-haiku-5-5")) + job.help(chosen: rating("claude-fable-5-2")) + [job.title]
            XCTAssertFalse(all.joined().contains("$"), "\(job)")
            XCTAssertFalse(all.joined().contains("\u{2014}"), "\(job)")
        }
    }

    func testEachRowsMenuAndFieldAreNamedForVoiceOverByTheRow() {
        // One label for the menu and for OpenRouter's field, so five fields are not five times "Model".
        XCTAssertEqual(ModelJob.allCases.map(\.fieldLabel), ["Notes model", "Coach model", "People model", "Chat model", "Small jobs model"])
        XCTAssertEqual(Set(ModelJob.allCases.map(\.fieldLabel)).count, ModelJob.allCases.count)
        XCTAssertEqual(ModelJob.allCases.map(\.menuLabel).first, "Choose the Notes model")
        XCTAssertEqual(Set(ModelJob.allCases.map(\.menuLabel)).count, ModelJob.allCases.count)
    }

    func testAListOfModelsIsOnlyForTheProviderItWasReadFrom() {
        let claude = [ModelInfo(id: "claude-sonnet-4-5", name: "Claude Sonnet 4.5")], open = [ModelInfo(id: "gpt-5", name: "GPT-5")]
        var list = ProviderModels()
        XCTAssertEqual(list.models(for: .anthropic), [], "nothing read yet")
        list = ProviderModels(provider: .anthropic, models: claude)
        XCTAssertEqual(list.models(for: .anthropic), claude)
        // The provider changed and its list is still on the way: no row lists the models of the provider before.
        XCTAssertEqual(list.models(for: .openai), [])
        // A late answer for the provider before changes nothing for the provider of now.
        list = ProviderModels(provider: .anthropic, models: claude)
        XCTAssertEqual(list.models(for: .openai), [])
        list = ProviderModels(provider: .openai, models: open)
        XCTAssertEqual(list.models(for: .openai), open)
        XCTAssertEqual(list.models(for: .anthropic), [])
    }
}
