import XCTest
@testable import MossadCore

/// The catch-up of the persona step: the sentences that an older word check refused and the first archetypes are
/// written for every person in one run, and everything else keeps the usual pace.
final class PersonaCatchUpTests: XCTestCase {
    private let t0 = PersonaTraitsTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private var store: PersonaStore { PersonaStore(paths: paths) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persona-catch-up-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: Made-up people and habits

    private static let habits: [(String, String)] = [
        ("order", "answer_first"), ("evidence", "comparison"), ("risk", "downside_first"), ("decision", "in_the_room"), ("detail", "big_picture"),
        ("objection", "by_question"), ("trust", "follow_through"), ("pace", "short_turns"), ("authority", "decides_alone"), ("drivers", "cost"),
    ]

    private func people(_ names: [String]) throws -> [Person] {
        let made = names.map { Person(displayName: $0, origin: .voiceNaming, at: t0) }
        try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: paths.people).replaceAll([Person(displayName: "Avery Webb", isOwner: true, origin: .voiceNaming, at: t0)] + made)
        return made
    }

    private static let seven = ["Sam Carter", "Ana Ruiz", "Lee Park", "Kit Moss", "Noor Hale", "Remy Stone", "Tess Lind"]

    private enum Text { case none, refused(check: Int?), passed }

    /// A file with `habits` habits, each heard on `days` days, and for each the sentence of `text`.
    @discardableResult
    private func file(_ person: Person, habits: Int = 3, days: Int = 6, text: Text = .refused(check: nil)) throws -> String {
        let id = person.id.rawValue
        var p = Persona(person: id, updated: t0)
        for (dimension, value) in Self.habits.prefix(habits) {
            p.evidence += (0..<days).map { PersonaTraitsTests.moment($0 * 3 + 1, dimension, value) }
            let key = "\(id)|\(dimension)|\(value)|any"
            switch text {
            case .none: break
            case .refused(let check):
                var t = PersonaText(statement: "", soDoThis: "", rating: .medium, written: t0, calls: days, counter: 0)
                t.refused = ["topic: plan"]
                t.check = check
                p.texts[key] = t
            case .passed:
                p.texts[key] = PersonaText(statement: "When a figure comes up, Sam asks what it compares with.", soDoThis: "Bring a comparison.", rating: .medium,
                                           written: t0, calls: days, counter: 0)
            }
        }
        try store.save(p)
        return id
    }

    private var now: Date { t0.addingTimeInterval(40 * 86_400) }

    private func runner(_ model: CatchUpStubModel, after seconds: TimeInterval = 0) -> PersonaRunner {
        let at = now.addingTimeInterval(seconds)
        return PersonaRunner(paths: paths, llm: model, owner: "Avery Webb", now: { at })
    }

    /// Each person asked an hour ago: inside the gap of 20 hours, for the sentences and for the archetype.
    private func askedAnHourAgo(_ ids: [String], archetypes: Bool = false) {
        var ledger = PersonaLedger.load(from: store.directory)
        for id in ids {
            ledger.written[id] = now.addingTimeInterval(-3600)
            if archetypes { ledger.archetypes[id] = now.addingTimeInterval(-3600) }
        }
        ledger.save(to: store.directory)
    }

    private func texts(_ id: String) throws -> [PersonaText] { Array(try XCTUnwrap(try store.load(id)).texts.values) }

    // MARK: The catch-up

    func testOneRunWritesTheDueSentencesAndTheFirstArchetypeOfEveryPersonAndTheNextRunSendsNothing() async throws {
        let ids = try people(Self.seven).map { try file($0) }
        askedAnHourAgo(ids)
        let model = CatchUpStubModel()
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertNil(report.stopped)
        XCTAssertEqual(report.people, 7, "more people than the 5 of the usual pace, each inside the gap of 20 hours")
        XCTAssertEqual(report.archetypes, 7, "the sentences passed, so each person got the first archetype in the same run")
        XCTAssertEqual(report.requests, 14)
        XCTAssertEqual(model.log.count, 14)
        for id in ids {
            let all = try texts(id)
            XCTAssertEqual(all.count, 3)
            XCTAssertTrue(all.allSatisfy { !$0.statement.isEmpty && $0.check == PersonaWords.checkVersion })
            XCTAssertEqual(try store.load(id)?.archetype?.name, "The Auditor")
        }
        let again = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0, "the catch-up ends by itself")
        XCTAssertEqual(model.log.count, 14, "no request at all")
    }

    func testAPersonGetsTheSentencesThenTheArchetypeAndThePeopleWithTheMostCallsComeFirst() async throws {
        let made = try people(["Sam Carter", "Ana Ruiz", "Lee Park"])
        try file(made[0], days: 7)
        try file(made[1], days: 9)
        try file(made[2], days: 6)
        let model = CatchUpStubModel()
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(report.requests, 6)
        XCTAssertEqual(model.log, ["sentences 9", "archetype 9", "sentences 7", "archetype 7", "sentences 6", "archetype 6"],
                       "a person's card is whole before the next person starts")
    }

    func testAPersonWithMoreThanEightDueSentencesGetsTheNextRequestInTheSameRun() async throws {
        let id = try file(try people(["Sam Carter"])[0], habits: 10)
        askedAnHourAgo([id])
        let model = CatchUpStubModel()
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(model.blocks.prefix(2), [8, 2], "8 traits in a request, and the rest in the next one")
        XCTAssertEqual(model.log.filter { $0.hasPrefix("sentences") }.count, 2)
        XCTAssertEqual(report.people, 1, "one person")
        XCTAssertEqual(try texts(id).filter { !$0.statement.isEmpty && $0.check == PersonaWords.checkVersion }.count, 10)
        let again = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0)
    }

    func testASentenceThatWaitsForAnotherReasonGoesAlongInTheRequestOfTheCatchUp() async throws {
        let sam = try people(["Sam Carter"])[0]
        let id = try file(sam, habits: 1)
        var p = try XCTUnwrap(try store.load(id))
        p.evidence += [1, 4].map { PersonaTraitsTests.moment($0, "risk", "downside_first") }
        try store.save(p)
        askedAnHourAgo([id])
        let model = CatchUpStubModel()
        _ = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(model.blocks.first, 2, "one request for the person holds both")
        XCTAssertTrue(try XCTUnwrap(model.users.first).contains("\n\nT1 | Order and format"), "the sentence of the older check comes first")
        XCTAssertEqual(try texts(id).count, 2)
    }

    // MARK: It ends by itself

    func testWhatTheCheckOfNowRefusesTwiceIsNotTriedAgain() async throws {
        let ids = try people(["Sam Carter", "Ana Ruiz"]).map { try file($0) }
        let model = CatchUpStubModel(sentences: .refused)
        let report = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(model.log.count, 4, "each person asked, and once more with the reasons")
        XCTAssertEqual(report.requests, 2)
        for id in ids {
            XCTAssertTrue(try texts(id).allSatisfy { $0.statement.isEmpty && $0.check == PersonaWords.checkVersion })
            XCTAssertNil(try store.load(id)?.archetype, "no shown trait, so no archetype")
        }
        let again = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(again.requests, 0)
        XCTAssertEqual(model.log.count, 4)
        let nextDay = await runner(model, after: 30 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(nextDay.requests, 0, "at the person's next call, as before")
    }

    func testAReplyThatLeavesASentenceOutOrComesInAnotherShapeCountsAsTried() async throws {
        let ids = try people(["Sam Carter", "Ana Ruiz"]).map { try file($0) }
        for mode in [CatchUpStubModel.Sentences.leftOut, .malformed] {
            for person in ids {
                var p = try XCTUnwrap(try store.load(person))
                for key in p.texts.keys { p.texts[key]?.check = nil }
                try store.save(p)
            }
            PersonaLedger().save(to: store.directory)
            let model = CatchUpStubModel(sentences: mode)
            let report = await runner(model).run(since: nil, only: [], isLive: { false })
            XCTAssertEqual(report.requests, 2, "\(mode): each person asked once")
            XCTAssertNil(report.stopped, "\(mode): the others still get theirs")
            for id in ids {
                XCTAssertTrue(try texts(id).allSatisfy { $0.statement.isEmpty && $0.check == PersonaWords.checkVersion && $0.refused == ["topic: plan"] },
                              "\(mode): the refusal of before stays, under the check of now")
            }
            let again = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
            XCTAssertEqual(again.requests, 0, "\(mode)")
            XCTAssertEqual(model.log.count, 2, "\(mode)")
        }
    }

    func testAFirstArchetypeThatFailsOrIsRefusedIsNotAskedAgainAtTheNextRun() async throws {
        for mode in [CatchUpStubModel.Archetypes.malformed, .refused] {
            try? FileManager.default.removeItem(at: store.directory)
            _ = try people(["Sam Carter", "Ana Ruiz"]).map { try file($0, text: .passed) }
            let model = CatchUpStubModel(archetypes: mode)
            let report = await runner(model).run(since: nil, only: [], isLive: { false })
            XCTAssertEqual(report.requests, 2, "\(mode): each person asked")
            XCTAssertEqual(report.archetypes, 0)
            XCTAssertNil(report.stopped)
            let asked = model.log.count
            let again = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
            XCTAssertEqual(again.requests, 0, "\(mode): the next try has the usual pace")
            XCTAssertEqual(model.log.count, asked)
        }
    }

    // MARK: What stops it

    func testACallStopsTheCatchUpAndTheNextRunGoesOnWithTheRest() async throws {
        let ids = try people(Self.seven).map { try file($0) }
        let model = CatchUpStubModel()
        let stopped = await runner(model).run(since: nil, only: [], isLive: { model.log.count >= 4 })
        XCTAssertEqual(stopped.stopped, "a call is being recorded")
        XCTAssertEqual(stopped.requests, 4, "two people have their sentences and their archetype")
        let rest = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
        XCTAssertNil(rest.stopped)
        XCTAssertEqual(rest.requests, 10, "the other five, and nobody twice")
        XCTAssertTrue(try ids.allSatisfy { try store.load($0)?.archetype?.isEmpty == false })
    }

    func testTheCapStopsTheCatchUpAndAPhaseWithNoWritesSendsNothing() async throws {
        _ = try people(Self.seven).map { try file($0) }
        let model = CatchUpStubModel()
        let none = await runner(model).run(since: nil, only: [], writeLimit: 0, isLive: { false })
        XCTAssertEqual(none.requests, 0, "a phase that reads calls writes nothing")
        let capped = await runner(model).run(since: nil, only: [], isLive: { false }, canSpend: { _ in model.log.count < 3 }, price: { _, _ in 0.01 })
        XCTAssertEqual(capped.stopped, "the cap")
        XCTAssertEqual(model.log.count, 3)
    }

    // MARK: The usual pace

    func testNewSentencesKeepFivePeopleForARunAndTwentyHoursForAPerson() async throws {
        _ = try people(Self.seven).map { try file($0, habits: 1, days: 2, text: .none) }
        let model = CatchUpStubModel(sentences: .leftOut)
        let first = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(first.requests, PersonaRunner.writesPerRun, "a sentence of a new habit is no catch-up")
        let second = await runner(model, after: 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(second.requests, 2, "the other two; the first five wait 20 hours")
        let third = await runner(model, after: 7200).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(third.requests, 0)
    }

    func testARefusalOfTheCheckOfNowWithANewCallWaitsForTheGap() async throws {
        let id = try file(try people(["Sam Carter"])[0], habits: 1, days: 3, text: .refused(check: PersonaWords.checkVersion))
        var p = try XCTUnwrap(try store.load(id))
        p.evidence.append(PersonaTraitsTests.moment(20))
        try store.save(p)
        askedAnHourAgo([id])
        let model = CatchUpStubModel()
        let soon = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(soon.requests, 0, "already tried with this check: one person once in 20 hours")
        let later = await runner(model, after: 20 * 3600).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(later.people, 1)
    }

    func testAnArchetypeOfANewBasisKeepsTheLimitAndTheGap() async throws {
        let ids = try people(Self.seven).map { try file($0, text: .passed) }
        for id in ids {
            var p = try XCTUnwrap(try store.load(id))
            p.archetype = PersonaArchetype(name: "The Planner", line: "Sam asks for the plan first.", superpower: "", kryptonite: "", written: t0, basis: ["pace|short_turns"])
            try store.save(p)
        }
        let model = CatchUpStubModel()
        let first = await runner(model).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(first.requests, PersonaRunner.writesPerRun, "a rewrite is no first archetype")
        askedAnHourAgo(ids, archetypes: true)
        let soon = await runner(model, after: 60).run(since: nil, only: [], isLive: { false })
        XCTAssertEqual(soon.requests, 0, "one person once in 20 hours")
    }
}

/// Answers a person's sentences for each trait of the request, and a person's archetype. `log` has one entry for
/// each request, with the most calls of a trait in it: people with different numbers of calls are told apart.
final class CatchUpStubModel: LanguageModel, @unchecked Sendable {
    enum Sentences { case passed, refused, leftOut, malformed }
    enum Archetypes { case good, refused, malformed }

    private let sentences: Sentences
    private let archetypes: Archetypes
    private let lock = NSLock()
    private var entries: [String] = []
    private var counts: [Int] = []
    private var texts: [String] = []

    var log: [String] { lock.withLock { entries } }
    /// The traits of each sentence request.
    var blocks: [Int] { lock.withLock { counts } }
    var users: [String] { lock.withLock { texts } }

    init(sentences: Sentences = .passed, archetypes: Archetypes = .good) {
        self.sentences = sentences
        self.archetypes = archetypes
    }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        let props = schema["properties"] as? [String: Any] ?? [:]
        let lines = user.split(separator: "\n").filter { $0.range(of: #"^T\d+ \| "#, options: .regularExpression) != nil }
        let calls = lines.compactMap { line in line.split(separator: "|").compactMap { part in part.trimmingCharacters(in: .whitespaces).hasSuffix(" calls") ? Int(part.trimmingCharacters(in: .whitespaces).dropLast(6)) : nil }.first }
            .max() ?? 0
        let out: [String: Any]
        if props["name"] != nil {
            lock.withLock { entries.append("archetype \(calls)") }
            switch archetypes {
            case .malformed: throw SummaryError.malformed
            case .good, .refused:
                out = ["name": archetypes == .good ? "The Auditor" : "The Micromanager", "line": "P1 asks what a figure compares with before a yes.",
                       "superpower": "P1 finds the gap in a figure before the team commits.", "kryptonite": "A new figure with no comparison loses P1, so bring one.",
                       "traits": ["T1", "T2"], "superpower_trait": "T1", "kryptonite_trait": "T2", "symbol": "scalemass"]
            }
        } else {
            lock.withLock {
                entries.append("sentences \(calls)")
                counts.append(lines.count)
                texts.append(user)
            }
            switch sentences {
            case .malformed: throw SummaryError.malformed
            case .leftOut: out = ["traits": [[String: Any]]()]
            case .passed, .refused:
                let statement = sentences == .passed ? "When a figure comes up, P1 asks what it compares with." : "P1 is anxious about a plan."
                out = ["traits": lines.indices.map { ["id": "T\($0 + 1)", "statement": statement, "so_do_this": "Bring a comparison.", "rating": "high"] }]
            }
        }
        return try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: out))
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}
