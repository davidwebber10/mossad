import XCTest
@testable import MossadCore

/// The one wiring of the models: each job's requests go to the model of its row, in the app and in a worker.
final class ServiceSettingsModelsTests: XCTestCase {
    private var made: MadeUpSuite!
    private var defaults: UserDefaults { made.defaults }

    override func setUpWithError() throws {
        made = try MadeUpSuite(self)
    }

    private func settings() -> ServiceSettings { .read(defaults, fullUserName: "Avery Webb") }

    private func model(_ llm: (any LanguageModel)?) -> String? {
        llm.flatMap { Mirror(reflecting: $0).children.first { $0.label == "model" }?.value as? String }
    }

    func testTheFourNewKeysAreReadAndEmptyByDefault() {
        XCTAssertEqual(settings().models, ModelChoices())
        defaults.set("claude-sonnet-5-5", forKey: "aiModel")
        defaults.set("claude-opus-5-5", forKey: "aiModelCoach")
        defaults.set("latest:fable", forKey: "aiModelPeople")
        defaults.set("claude-haiku-5-5", forKey: "aiModelChat")
        defaults.set("latest:haiku", forKey: "aiModelSmall")
        XCTAssertEqual(settings().models, ModelChoices(notes: "claude-sonnet-5-5", coach: "claude-opus-5-5", people: "latest:fable",
                                                       chat: "claude-haiku-5-5", small: "latest:haiku"))
    }

    func testEachJobGetsTheModelOfItsRow() {
        defaults.set("claude-sonnet-5-5", forKey: "aiModel")
        defaults.set("claude-opus-5-5", forKey: "aiModelCoach")
        defaults.set("claude-haiku-5-5", forKey: "aiModelChat")
        let s = settings()
        let key: (APIKey) -> String? = { _ in "k" }
        XCTAssertEqual(model(s.languageModel(key: key, usage: nil)), "claude-sonnet-5-5", "the function of before is the Notes model")
        XCTAssertEqual(model(s.languageModel(for: .notes, key: key, usage: nil)), "claude-sonnet-5-5")
        XCTAssertEqual(model(s.languageModel(for: .coach, key: key, usage: nil)), "claude-opus-5-5")
        XCTAssertEqual(model(s.languageModel(for: .people, key: key, usage: nil)), "claude-fable-5-2")
        XCTAssertEqual(model(s.languageModel(for: .chat, key: key, usage: nil)), "claude-haiku-5-5")
        XCTAssertEqual(model(s.liveChatModel(key: key, usage: nil)), "claude-haiku-5-5")
        XCTAssertEqual(model(s.languageModel(for: .habits, key: key, usage: nil)), "claude-sonnet-5-5")
        XCTAssertEqual(model(s.languageModel(for: .liveTitle, key: key, usage: nil)), "claude-haiku-5-5")
        XCTAssertEqual(model(s.languageModel(for: .commitments, key: key, usage: nil)), "claude-sonnet-5-5")
        XCTAssertEqual(s.plan(for: .people)?.name, "claude-fable-5-2")
        XCTAssertEqual(s.plan(for: .people)?.service, .claude)
        XCTAssertEqual(s.plan(for: .habits)?.name, "claude-sonnet-5-5")
    }

    func testAChosenSmallModelRunsTheSmallSteps() {
        defaults.set("claude-haiku-5-5", forKey: "aiModelSmall")
        let s = settings()
        for step in ModelJob.SmallStep.allCases {
            XCTAssertEqual(model(s.languageModel(for: step, key: { _ in "k" }, usage: nil)), "claude-haiku-5-5", "\(step)")
            XCTAssertEqual(s.plan(for: step)?.name, "claude-haiku-5-5", "\(step)")
        }
        XCTAssertEqual(model(s.languageModel(for: .coach, key: { _ in "k" }, usage: nil)), "claude-opus-5-5", "the other jobs do not follow it")
    }

    func testNoJobHasAModelWithoutTheKeyOrWithoutAChoiceWhereTheProviderHasNoDefault() {
        var s = settings()
        for job in ModelJob.allCases {
            XCTAssertNil(s.languageModel(for: job, key: { _ in nil }, usage: nil), "\(job)")
        }
        XCTAssertNil(s.languageModel(for: .habits, key: { _ in nil }, usage: nil))
        XCTAssertNil(s.liveChatModel(key: { _ in nil }, usage: nil))
        XCTAssertNotNil(s.plan(for: .coach), "an estimate needs no key")
        defaults.set("openrouter", forKey: "aiProvider")
        s = settings()
        XCTAssertNil(s.languageModel(for: .coach, key: { _ in "k" }, usage: nil), "OpenRouter waits for a model")
        XCTAssertNil(s.plan(for: .coach))
        defaults.set("acme/x", forKey: "aiModelCoach")
        s = settings()
        XCTAssertEqual(model(s.languageModel(for: .coach, key: { _ in "k" }, usage: nil)), "acme/x")
        XCTAssertNil(s.languageModel(for: .notes, key: { _ in "k" }, usage: nil), "a Coach model is no Notes model")
        XCTAssertEqual(s.plan(for: .coach)?.service, .openrouter)
    }

    func testALocalServerNeedsNoKeyAndGetsItsAddressForEachJob() throws {
        defaults.set("localServer", forKey: "aiProvider")
        defaults.set("llama-made-up", forKey: "aiModel")
        defaults.set("qwen-made-up", forKey: "aiModelCoach")
        defaults.set("http://127.0.0.1:1234", forKey: "localServerURL")
        let s = settings()
        let coach = try XCTUnwrap(s.languageModel(for: .coach, key: { _ in nil }, usage: nil))
        XCTAssertEqual(model(coach), "qwen-made-up")
        XCTAssertEqual((Mirror(reflecting: coach).children.first { $0.label == "baseURL" }?.value as? URL)?.absoluteString, "http://127.0.0.1:1234/v1")
        XCTAssertEqual(model(s.languageModel(for: .people, key: { _ in nil }, usage: nil)), "llama-made-up")
        XCTAssertEqual(s.plan(for: .coach)?.service, .local)
    }

    /// The people steps: the habit pass and small talk on the small step's model, the read on the People model.
    func testThePeopleStepsGetTheirTwoModels() {
        defaults.set("claude-opus-5-5", forKey: "aiModel")
        var models = settings().peopleModels(key: { _ in "k" }, usage: nil)
        XCTAssertEqual(models.persona?.name, "claude-sonnet-5-5")
        XCTAssertEqual(models.read?.name, "claude-fable-5-2")
        defaults.set("claude-haiku-5-5", forKey: "aiModelSmall")
        defaults.set("claude-opus-5-5", forKey: "aiModelPeople")
        models = settings().peopleModels(key: { _ in "k" }, usage: nil)
        XCTAssertEqual(models.persona?.name, "claude-haiku-5-5")
        XCTAssertEqual(models.read?.name, "claude-opus-5-5")
        XCTAssertEqual(models.read?.service, .claude)
        XCTAssertEqual(model(models.read?.llm), "claude-opus-5-5")
        let none = settings().peopleModels(key: { _ in nil }, usage: nil)
        XCTAssertNil(none.persona)
        XCTAssertNil(none.read)
    }
}
