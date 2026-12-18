import XCTest
@testable import MossadCore

/// A model that answers each portrait request with the next made-up answer (the last one again when no more are
/// left), and the owner's request with dials made from the ids of the request. It keeps what it was asked.
final class PortraitStubModel: LanguageModel, @unchecked Sendable {
    private var answers: [[String: Any]]
    private(set) var users: [String] = []
    private(set) var systems: [String] = []
    private(set) var purposes: [UsageEvent.Purpose] = []
    /// Runs while a request is out, with the request's number from 1.
    var during: ((Int) -> Void)?
    /// The requests, counted from 1, that fail.
    var failsAt: Set<Int> = []
    var fails = false
    /// The owner's dials from the ids of the owner's lines in the request, call by call.
    var ownerDials: ([[String]]) -> [[String: Any]] = { calls in
        guard calls.count >= 2 else { return [] }
        return [["id": "order", "place": "leansRight", "from": [calls[0][0], calls[1][0]]], ["id": "pace", "place": "right", "from": [calls[0][0], calls[1][0]]],
                ["id": "risk", "place": "left", "from": [calls[0][0]]], ["id": "detail", "place": "unknown", "from": []]]
    }

    /// What a real model does with its usage log: one row for each request.
    var log: UsageLog?
    var tokens: (input: Int, output: Int, model: String)?

    init(_ answers: [[String: Any]]) { self.answers = answers }

    var ownerRequests: [String] { users.filter { !$0.contains("The coach's read of P1") } }
    var personRequests: [String] { users.filter { $0.contains("The coach's read of P1") } }

    func json<Output: Decodable>(system: String, user: String, schema: [String: Any], effort: Effort, purpose: UsageEvent.Purpose, as: Output.Type) async throws -> Output {
        users.append(user)
        systems.append(system)
        purposes.append(purpose)
        during?(users.count)
        if fails || failsAt.contains(users.count) { throw SummaryError.malformed }
        if let tokens { log?.record(UsageEvent(date: Date(), callID: nil, service: .claude, purpose: purpose, model: tokens.model, inputTokens: tokens.input, outputTokens: tokens.output)) }
        let answer: [String: Any]
        if user.contains("The coach's read of P1") {
            guard let next = answers.first else { throw SummaryError.malformed }
            if answers.count > 1 { answers.removeFirst() }
            answer = next
        } else {
            var calls: [String: [String]] = [:], order: [String] = []
            let regex = try NSRegularExpression(pattern: #"Owner \[(C\d+)(L\d+)\]"#)
            for m in regex.matches(in: user, range: NSRange(user.startIndex..., in: user)) {
                let call = String(user[Range(m.range(at: 1), in: user)!]), line = String(user[Range(m.range(at: 2), in: user)!])
                if calls[call] == nil { order.append(call) }
                calls[call, default: []].append(call + line)
            }
            answer = ["dials": ownerDials(order.map { calls[$0] ?? [] })]
        }
        return try JSONDecoder().decode(Output.self, from: JSONSerialization.data(withJSONObject: answer))
    }

    func runTools(system: String, history: [ChatMessage], question: String, tools: [ToolSpec], purpose: UsageEvent.Purpose,
                  execute: @escaping @Sendable (String, [String: Any]) -> String) async throws -> String { "" }
}

/// The portrait's request and what code does with the answer. Stub models only.
final class PersonPortraitWriterTests: XCTestCase {
    private var world: PersonPageWorld!
    private let now = PersonPageWorld.now

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func context(records: [CallRecord]? = nil) -> PersonReadEvidence.Context {
        let saved = CoachPeople(people: world.people)
        let store = PersonaStore(paths: world.paths)
        let personas = ["id-sam", "id-owner", "id-dana", "id-lee1"].compactMap { store.persona(of: $0, saved: saved) }
        return PersonReadEvidence.Context(records: records ?? world.records, personas: personas, ledger: PersonaLedger.load(from: store.directory), saved: saved,
                                          owner: PersonPageWorld.owner, facts: [])
    }

    private func samInput(_ brief: PersonBrief? = nil) -> PersonPortraitWriter.Input {
        PersonPortraitWriter.input(person: "id-sam", name: "Sam Carter", brief: brief ?? world.samRead, context: context(),
                                   talk: PersonPageData.Talk(share: .init(you: 0.34, them: 0.66), questions: .init(you: 3, them: 5)))
    }

    static var good: [String: Any] { [
        "name": "The Baseline Keeper", "line": "P1 wants to know what a number was measured against before she trusts it.",
        "superpower": "P1 finds the missing baseline before a plan costs money.", "superpower_from": "R1",
        "kryptonite": "A claim with no source loses P1, so bring the source.", "kryptonite_from": "R8",
        "symbol": "ruler",
        "chips": [["words": "Asks for the baseline", "from": "R1"], ["words": "Names the risk first", "from": "R2"], ["words": "Comes back in two days", "from": "R9"]],
        "dials": [["id": "order", "place": "left", "from": ["R6"]], ["id": "detail", "place": "leansRight", "from": ["R8", "R1"]],
                  ["id": "decision", "place": "right", "from": ["R9"]], ["id": "risk", "place": "right", "from": ["R2"]],
                  ["id": "objection", "place": "unknown", "from": []], ["id": "pace", "place": "middle", "from": ["R4"]]],
    ] }

    private func with(_ changes: [String: Any]) -> [String: Any] { Self.good.merging(changes) { _, new in new } }

    private let savedNames = ["Sam", "Carter", "Avery", "Webb", "Ana", "Ruiz", "Lou", "Park", "Dana", "Lee", "Samuel"]

    // MARK: The request

    func testTheRequestHoldsTheReadByHandlesAndNoSavedNameButTheFirstNameLine() throws {
        var brief = world.samRead
        // A read as an older check may have left it: the owner's name, another person's whole name.
        brief.sections[0].points[0].text = "Sam Carter asks Avery what a number compares with, as Ana Ruiz does."
        let input = samInput(brief)
        let user = PersonPortraitWriter.user(input, current: nil)
        let lines = user.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "P1's first name: Sam")
        let rest = lines.dropFirst().joined(separator: "\n")
        for name in savedNames { XCTAssertFalse(rest.contains(name), name) }
        XCTAssertTrue(rest.contains("The coach's read of P1, from 30 calls:"), rest)
        XCTAssertTrue(rest.contains("R0 | headline | P1 trusts a claim only after she sees what it was measured against."), rest)
        XCTAssertTrue(rest.contains("R1 | How P1 thinks | P1 asks Owner what a number compares with, as Other does."), rest)
        XCTAssertTrue(rest.contains("    P1 said: \u{201C}What does that compare with?\u{201D}"), rest)
        XCTAssertTrue(rest.contains("R6 | How to engage P1 | Give P1 the answer and its baseline in one sentence, then stop. She asks for the path when she wants it. "
                                    + "Try: We are 4 points over plan"), rest)
        XCTAssertTrue(rest.contains("Talk numbers, counted by code: the Owner has 34% and P1 66% of the talk in their 1:1s; questions in each call: the Owner 3, P1 5."), rest)
        XCTAssertTrue(rest.contains("order: left = Answer first, right = Path first"))
        XCTAssertTrue(rest.contains("pace: left = Short turns, right = Long turns"))
        XCTAssertEqual(input.points.map(\.id), (0...9).map { "R\($0)" })
        XCTAssertLessThanOrEqual(input.points.map(\.proofs.count).max() ?? 0, 2)
        // A moment whose line is gone gives no proof and no pointer.
        XCTAssertEqual(input.points[3].moments.count, 2)
    }

    func testACallThatLeftGivesNoProofAndNoMoment() {
        let all = samInput()
        XCTAssertTrue(all.points[1].proofs.contains("What does that compare with?"))
        XCTAssertTrue(all.points.flatMap(\.moments).contains { $0.callID == "c1" })
        let input = PersonPortraitWriter.input(person: "id-sam", name: "Sam Carter", brief: world.samRead, context: context(), gone: ["c1"])
        XCTAssertFalse(input.points.flatMap(\.proofs).contains("What does that compare with?"))
        XCTAssertFalse(input.points.flatMap(\.moments).contains { $0.callID == "c1" })
        XCTAssertEqual(input.points.map(\.text), all.points.map(\.text), "the read's own words stay")
        XCTAssertFalse(PersonPortraitWriter.user(input, current: nil).contains("What does that compare with?"))
        XCTAssertEqual(PersonPortraitWriter.momentCalls(world.samRead).contains("c1"), true)
    }

    func testAReadHasPointsWithAHeadlineOrOnePointWithWords() {
        XCTAssertTrue(PersonPortraitWriter.hasPoints(world.samRead))
        XCTAssertTrue(PersonPortraitWriter.hasPoints(PersonBrief(headline: "Sam checks first.", sections: [], calls: 6, updated: now)))
        let blank = PersonBrief(headline: " ", sections: [PersonBrief.Section(title: "T", points: [PersonBrief.Point(text: "", moments: [])])], calls: 6, updated: now)
        XCTAssertFalse(PersonPortraitWriter.hasPoints(blank))
        XCTAssertTrue(PersonPortraitWriter.input(person: "id-sam", name: "Sam Carter", brief: blank, context: context()).points.isEmpty)
    }

    /// The limit of the handles, as a known fact: the read's own helper replaces whole names, and the first names
    /// of the person and the owner. Another saved person's first name alone, in the read's own words, stays.
    func testAnotherSavedPersonsLoneFirstNameStaysInTheReadsWords() throws {
        var brief = world.samRead
        brief.sections[0].points[0].text = "Sam asks Ana for the baseline, and Ana Ruiz sends it. Avery waits."
        let user = PersonPortraitWriter.user(samInput(brief), current: nil)
        XCTAssertTrue(user.contains("R1 | How P1 thinks | P1 asks Ana for the baseline, and Other sends it. Owner waits."), user)
    }

    func testTheRequestSaysWhatTheCardIsForAndThatADialMayBeUnknown() {
        let system = PersonPortraitWriter.system
        XCTAssertTrue(system.contains("from the coach's read of that person"))
        XCTAssertTrue(system.contains("in 5 seconds"))
        XCTAssertTrue(system.contains("would fit any colleague is wrong"))
        XCTAssertTrue(system.contains("Never the headline's words again"))
        XCTAssertTrue(system.contains("A dial is unknown unless at least one point of the read shows it. Do not guess from P1's job"))
        XCTAssertFalse(system.contains("habits that code counted"))
        XCTAssertFalse(system.contains("\u{2014}"))
        XCTAssertFalse(OwnerPortraitWriter.system.contains("\u{2014}"))
    }

    func testTheNameOfNowTheOwnersNameAndTheRefusedNamesAreSaidAsTheCountedWriterSaysThem() {
        var current = PersonaArchetype(name: "The Auditor", line: "L", superpower: "S", kryptonite: "K", written: now, refusedNames: ["The Skeptic"])
        var user = PersonPortraitWriter.user(samInput(), current: current)
        XCTAssertTrue(user.contains("The name now: The Auditor. Keep it when it still fits."))
        XCTAssertTrue(user.contains("The Owner refused these names, never use them: The Skeptic"))
        current.rename(to: "Sam the Number Friend", now: now)
        user = PersonPortraitWriter.user(samInput(), current: current)
        XCTAssertTrue(user.contains("The Owner gave P1 this name, and it stays: P1 the Number Friend. Write the line, the tiles, the chips, and the symbol to fit it."), user)
        XCTAssertFalse(user.contains("The name now"))
    }

    // MARK: The answer

    func testASentenceThatEndsWithTwoPeriodsEndsWithOne() async throws {
        let model = PortraitStubModel([with(["kryptonite": "A claim with no source loses P1. Bring the source..", "line": "P1 asks for the baseline.."])])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: nil, sameRead: false, now: now)
        let a = try XCTUnwrap(made.archetype)
        XCTAssertEqual(a.kryptonite, "A claim with no source loses Sam. Bring the source.")
        XCTAssertEqual(a.line, "Sam asks for the baseline.")
        XCTAssertEqual(PersonPortraitWriter.tidy("She waits..."), "She waits...", "three periods are the writer's own")
    }

    func testAGoodAnswerGivesTheArchetypeTheChipsAndTheDialsWithTheirMoments() async throws {
        let model = PortraitStubModel([Self.good])
        let input = samInput()
        let (made, answers) = try await PersonPortraitWriter(llm: model).write(input, current: nil, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 1)
        XCTAssertEqual(model.purposes, [.coach], "counted as the reads are")
        XCTAssertEqual(answers.count, 1)
        let a = try XCTUnwrap(made.archetype)
        XCTAssertEqual(a.name, "The Baseline Keeper")
        XCTAssertEqual(a.line, "Sam wants to know what a number was measured against before she trusts it.", "the first name is back in the line")
        XCTAssertEqual(a.superpower, "Sam finds the missing baseline before a plan costs money.")
        XCTAssertEqual(a.symbol, "ruler")
        XCTAssertTrue(a.fromRead)
        XCTAssertTrue(a.traits.isEmpty && a.basis.isEmpty && a.superpowerTrait == nil && a.kryptoniteTrait == nil)
        XCTAssertTrue(made.refused.isEmpty)

        let p = made.portrait
        XCTAssertEqual(p.calls, 30)
        XCTAssertEqual(p.readUpdated, world.samRead.updated)
        XCTAssertEqual(p.dials.map(\.dimension), ["order", "detail", "decision", "risk", "pace"], "unknown is no dial")
        XCTAssertEqual(p.dials.map(\.place), [.left, .leansRight, .right, .right, .middle])
        XCTAssertEqual(p.dials[0].moments, [world.pointer("c1", "all I needed")])
        XCTAssertEqual(p.dials[1].moments.count, 3, "the moments of the first points, 3 in all")
        XCTAssertEqual(p.dials[1].moments.first, world.pointer("c0", "As of when"))
        XCTAssertEqual(p.chips.map(\.words), ["Asks for the baseline", "Names the risk first", "Comes back in two days"])
        XCTAssertEqual(p.chips[0].moments.first, world.pointer("c1", "compare with"))
        XCTAssertEqual(p.superpowerMoments.first, world.pointer("c1", "compare with"))
        XCTAssertEqual(p.kryptoniteMoments.count, 3)

        // Each item keeps the ids of the read's own points that it stands on.
        let read = world.samRead
        func id(_ section: Int, _ point: Int) -> String { PersonPageData.id(of: read.sections[section].points[point]) }
        XCTAssertEqual(input.points.map(\.point).first, PersonBrief.Point.id(of: read.headline))
        XCTAssertEqual(Set(input.points.compactMap(\.point)), read.pointIDs)
        XCTAssertEqual(p.dials[1].points, [input.points[8].point, input.points[1].point].compactMap { $0 })
        XCTAssertEqual(p.dials[3].points, [id(0, 1)], "risk stands on the second point of the first section")
        XCTAssertEqual(p.chips[1].points, [id(0, 1)])
        XCTAssertEqual(p.superpowerPoints, [id(0, 0)])
        XCTAssertEqual(p.kryptonitePoints, [input.points[8].point].compactMap { $0 })
        XCTAssertFalse(p.isStale(read: read.pointIDs))
    }

    func testAnIDThatIsNoPointDropsItsDialOrChipAndKeepsATilesWords() async throws {
        let answer = with(["superpower_from": "R44", "kryptonite_from": "",
                           "chips": [["words": "Asks for the baseline", "from": "R1"], ["words": "Reads every footnote", "from": "R77"]],
                           "dials": [["id": "order", "place": "left", "from": ["R99", "T1"]], ["id": "risk", "place": "right", "from": ["R99", "R2"]],
                                     ["id": "pace", "place": "left", "from": []]]])
        let (made, _) = try await PersonPortraitWriter(llm: PortraitStubModel([answer])).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(made.portrait.dials.map(\.dimension), ["risk"], "a place that no point shows is a guess")
        XCTAssertEqual(made.portrait.dials.first?.moments.count, 2)
        XCTAssertEqual(made.portrait.chips.map(\.words), ["Asks for the baseline"])
        XCTAssertEqual(made.archetype?.superpower, "Sam finds the missing baseline before a plan costs money.", "a tile keeps its words with no proof")
        XCTAssertEqual(made.portrait.superpowerMoments, [])
        XCTAssertEqual(made.portrait.kryptoniteMoments, [])
        XCTAssertEqual(made.dropped, 5)
        XCTAssertTrue(made.refused.isEmpty)
    }

    func testThePrivacyListAndAnotherPersonsNameRefuseAndTheSecondRefusalKeepsTheDials() async throws {
        let bad = with(["line": "P1 worries about her family before a number.", "kryptonite": "A plan from Ana Ruiz loses P1."])
        // The second answer passes.
        let model = PortraitStubModel([bad, Self.good])
        var (made, answers) = try await PersonPortraitWriter(llm: model).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 2)
        XCTAssertEqual(answers.count, 2)
        XCTAssertEqual(made.requests, 2)
        XCTAssertTrue(model.users[1].contains("Your earlier answer was refused. Write it again without these: a word of the privacy list (family); the name of another person"),
                      model.users[1])
        XCTAssertFalse(model.users[1].contains("Ruiz") || model.users[1].contains("worries"), "never a saved name, never the refused answer")
        XCTAssertEqual(made.archetype?.name, "The Baseline Keeper")
        XCTAssertTrue(made.refused.isEmpty)

        // Refused both times: no archetype from this read, and the dials and chips that passed are kept.
        let twice = PortraitStubModel([bad])
        (made, answers) = try await PersonPortraitWriter(llm: twice).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(twice.users.count, 2, "once more, and no third time")
        XCTAssertEqual(made.refused, ["words.family", "otherPerson"])
        let empty = try XCTUnwrap(made.archetype)
        XCTAssertTrue(empty.isEmpty && empty.fromRead)
        XCTAssertEqual(empty.refused, ["words.family", "otherPerson"])
        XCTAssertFalse(empty.waitsForName, "not asked again until the read changes")
        XCTAssertEqual(made.portrait.dials.count, 5)
        XCTAssertEqual(made.portrait.chips.count, 3)

        // No second request when the cap has no room for it.
        let capped = PortraitStubModel([bad])
        _ = try await PersonPortraitWriter(llm: capped).write(samInput(), current: nil, sameRead: false, now: now, retry: { .settle })
        XCTAssertEqual(capped.users.count, 1)
    }

    func testAChipWithARefusedWordGoesAndTheRestStays() async throws {
        let answer = with(["chips": [["words": "Protects her family time", "from": "R1"], ["words": "Asks for the baseline", "from": "R1"]]])
        let model = PortraitStubModel([answer])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 1, "a chip is no reason to ask again")
        XCTAssertEqual(made.portrait.chips.map(\.words), ["Asks for the baseline"])
        XCTAssertEqual(made.droppedChips, 1)
        XCTAssertNotNil(made.archetype)
    }

    func testNoCheckOfStyle() async throws {
        // Words that the counted archetype's check refuses: a judging word, a topic, a long line. The read's writer is trusted.
        let answer = with(["name": "The Stubborn Freight Counter", "line": "P1 is stubborn about freight numbers and will not move until she has seen every one of them twice over, in every quarter."])
        let model = PortraitStubModel([answer])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 1)
        XCTAssertEqual(made.archetype?.name, "The Stubborn Freight Counter")
        XCTAssertTrue(made.refused.isEmpty)
    }

    func testAnOwnerGivenNameStays() async throws {
        var current = PersonaArchetype(name: "The Auditor", line: "Old line.", superpower: "S", kryptonite: "K", written: now.addingTimeInterval(-900), refusedNames: ["The Skeptic"])
        current.rename(to: "Sam the Number Friend", now: now)
        // The reply's own name is not used, so it is not checked either.
        let model = PortraitStubModel([with(["name": "The Skeptic"])])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: current, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 1)
        let a = try XCTUnwrap(made.archetype)
        XCTAssertEqual(a.name, "Sam the Number Friend")
        XCTAssertTrue(a.ownerNamed && a.fromRead)
        XCTAssertEqual(a.line, "Sam wants to know what a number was measured against before she trusts it.")
        XCTAssertEqual(a.refusedNames, ["The Skeptic"])

        // The rest refused twice: the card of before stays as it is, with the owner's name.
        let bad = PortraitStubModel([with(["line": "P1 worries about her family."])])
        let (kept, _) = try await PersonPortraitWriter(llm: bad).write(samInput(), current: current, sameRead: false, now: now)
        XCTAssertNil(kept.archetype, "nothing is saved over it")
        XCTAssertEqual(kept.refused, ["words.family"])
        XCTAssertEqual(kept.portrait.dials.count, 5)
    }

    func testANameThatTheOwnerRefusedCountsAsARefusal() async throws {
        var current = PersonaArchetype(name: "The Baseline Keeper", line: "L.", superpower: "S", kryptonite: "K", written: now, fromRead: true)
        current.refuse(now: now)
        XCTAssertTrue(current.waitsForName)
        let model = PortraitStubModel([Self.good, with(["name": "The Source Checker"])])
        var (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: current, sameRead: true, now: now)
        XCTAssertEqual(model.users.count, 2)
        XCTAssertTrue(model.users[0].contains("The Owner refused these names, never use them: The Baseline Keeper"))
        XCTAssertTrue(model.users[1].contains("Write it again without these: a name that the Owner refused"))
        XCTAssertEqual(made.archetype?.name, "The Source Checker")
        XCTAssertEqual(made.archetype?.refusals, 1, "the same read: the count of \"Not right\" in a row stays")
        XCTAssertEqual(made.archetype?.refusedNames, ["The Baseline Keeper"])

        // The same name twice: no archetype, and not asked again for this read.
        let again = PortraitStubModel([Self.good])
        (made, _) = try await PersonPortraitWriter(llm: again).write(samInput(), current: current, sameRead: true, now: now)
        XCTAssertEqual(made.refused, ["refusedName"])
        XCTAssertEqual(made.archetype?.isEmpty, true)
        XCTAssertEqual(made.archetype?.waitsForName, false)
        XCTAssertEqual(made.archetype?.refusedNames, ["The Baseline Keeper"])

        // A new read starts the count again.
        let fresh = PortraitStubModel([with(["name": "The Source Checker"])])
        (made, _) = try await PersonPortraitWriter(llm: fresh).write(samInput(), current: current, sameRead: false, now: now)
        XCTAssertEqual(made.archetype?.refusals, 0)
    }

    func testNoNameOrNoLineIsNoArchetypeAndTheRestIsKept() async throws {
        let model = PortraitStubModel([with(["name": " "])])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: nil, sameRead: false, now: now)
        XCTAssertEqual(model.users.count, 1, "nothing was refused: no second request")
        XCTAssertEqual(made.refused, ["empty"])
        XCTAssertEqual(made.archetype?.isEmpty, true)
        XCTAssertEqual(made.portrait.dials.count, 5)
        XCTAssertEqual(made.portrait.chips.count, 3)
    }

    func testARefusedAnswerLeavesACountedArchetypeThatShows() async throws {
        let counted = PersonaArchetype(name: "The Auditor", line: "Sam checks.", superpower: "S", kryptonite: "K", traits: ["id-sam|order|answer_first|any"], written: now,
                                       basis: ["order|answer_first"])
        let model = PortraitStubModel([with(["line": "P1 worries about her family."])])
        let (made, _) = try await PersonPortraitWriter(llm: model).write(samInput(), current: counted, sameRead: false, now: now)
        XCTAssertNil(made.archetype)
        XCTAssertEqual(made.portrait.dials.count, 5)
    }

    // MARK: The owner

    func testTheOwnersRequestHoldsNoNameAtAll() throws {
        var records = world.records
        // The owner's own first name, said by another voice.
        records[0].utterances.append(Utterance(track: .them, speakerLabel: "A", start: 5000, end: 5004, text: "Avery, did Sam Carter send the list to Avery Webb?"))
        let pack = try XCTUnwrap(OwnerPortraitWriter.pack(context: context(records: records)))
        let user = OwnerPortraitWriter.user(pack)
        for name in savedNames + ["P1"] { XCTAssertFalse(user.contains(name), name) }
        XCTAssertTrue(user.contains("Owner [C"), "each line of the owner has its id")
        XCTAssertTrue(user.contains("Owner, did Other send the list to Owner?"), "the owner's name in another voice's line")
        XCTAssertTrue(user.contains("| 1:1, the whole call"))
        XCTAssertTrue(user.contains("the parts in which the Owner speaks"))
        XCTAssertTrue(user.contains("order: left = Answer first, right = Path first"))
        XCTAssertFalse(pack.table.isEmpty)
        XCTAssertTrue(pack.table.values.allSatisfy { m in world.record(m.call.id).utterances.contains { $0.speakerKey == "me:A" && PersonaPointer(callID: m.call.id, utterance: $0) == m.pointer } },
                      "an id is a line of the owner")
        XCTAssertEqual(pack.left, 0)
    }

    func testTheOwnersPackIsTheNewestCallsUpToItsBudget() throws {
        let c = context()
        let whole = try XCTUnwrap(OwnerPortraitWriter.pack(context: c))
        let small = try XCTUnwrap(OwnerPortraitWriter.pack(context: c, budget: whole.text.count / 3))
        XCTAssertLessThan(small.calls, whole.calls)
        XCTAssertEqual(small.calls + small.left, whole.calls)
        XCTAssertLessThanOrEqual(small.text.count, whole.text.count / 3)
        XCTAssertTrue(whole.text.hasPrefix(small.text), "the newest calls first")
        XCTAssertEqual(OwnerPortraitWriter.packCharacters, 400_000)
        XCTAssertNil(OwnerPortraitWriter.pack(context: c, gone: Set(world.records.map(\.id))))
    }

    func testAnOwnersDialNeedsTheOwnersOwnLinesFromTwoCalls() throws {
        let pack = try XCTUnwrap(OwnerPortraitWriter.pack(context: context()))
        let byCall = Dictionary(grouping: pack.table.values, by: \.call.id)
        let calls = byCall.keys.sorted()
        let a = try XCTUnwrap(byCall[calls[0]]?.sorted { $0.id < $1.id }), b = try XCTUnwrap(byCall[calls[1]]?.first)
        let reply = OwnerPortraitWriter.Output(dials: [
            .init(id: "order", place: "leansRight", from: [a[0].id, b.id, a[1].id, a[0].id]),
            .init(id: "decision", place: "left", from: [a[0].id, a[1].id]),
            .init(id: "risk", place: "right", from: ["C999L1", b.id]),
            .init(id: "pace", place: "unknown", from: [a[0].id, b.id]),
        ])
        let made = OwnerPortraitWriter.checked(reply, pack: pack, calls: 40, now: now)
        XCTAssertEqual(made.portrait.dials.map(\.dimension), ["order"], "one call is an anecdote, and an id that is no line is no proof")
        XCTAssertEqual(made.portrait.dials.first?.place, .leansRight)
        XCTAssertEqual(made.portrait.dials.first?.moments, [a[0].pointer, b.pointer, a[1].pointer])
        XCTAssertEqual(made.dropped, 2)
        XCTAssertTrue(made.portrait.chips.isEmpty)
        XCTAssertEqual(made.portrait.calls, 40)
        // A call that left while the request was out is no proof.
        let after = OwnerPortraitWriter.checked(reply, pack: pack, calls: 40, now: now, isHere: { $0 != calls[1] })
        XCTAssertTrue(after.portrait.dials.isEmpty)
    }
}
