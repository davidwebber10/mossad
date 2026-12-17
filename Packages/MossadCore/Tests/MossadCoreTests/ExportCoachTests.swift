import XCTest
@testable import MossadCore

/// The exports of Coach › Weekly review, Coach › Goals, and a chat: the page's own words, the goal's chart from
/// `GoalProgress`, and a chat of a meeting that left or was deleted in no export.
final class ExportCoachTests: XCTestCase {
    private let owner = "Avery Webb"
    /// Dec 17, 2026 at noon, here.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
    private let day: TimeInterval = 86_400
    private var paths: Paths!

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    private func tools(_ records: [CallRecord] = [], leaving: Set<String>? = nil, now: Date? = nil) -> ChatTools {
        ChatTools(records: records, owner: owner, paths: paths, people: [], settings: ToolSettings(), now: now ?? self.now, leaving: leaving)
    }

    private func document(_ result: ExportResult?) throws -> ExportDocument {
        guard case .document(let d) = try XCTUnwrap(result).content else { throw XCTSkip("not a document") }
        return d
    }

    private func texts(_ d: ExportDocument, _ style: ExportTextStyle) -> [String] {
        d.blocks.compactMap { if case .text(let t, let s) = $0, s == style { t } else { nil } }
    }

    private func sections(_ d: ExportDocument) -> [String] { d.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } } }
    private func subsections(_ d: ExportDocument) -> [String] { d.blocks.compactMap { if case .subsection(let s) = $0 { s } else { nil } } }

    // MARK: Weekly review

    private func saveDigest(_ kind: String, start: Date, _ digest: WeeklyDigest) throws {
        try FileManager.default.createDirectory(at: paths.coach, withIntermediateDirectories: true)
        try JSONEncoder.coach.encode(digest).write(to: paths.coach.appendingPathComponent("email-\(kind)-\(Int(start.timeIntervalSince1970)).json"))
    }

    func testWeeklyReviewHoldsEachReviewThatWaitsNewestFirst() throws {
        try saveDigest("weekly", start: now.addingTimeInterval(-10 * day),
                       WeeklyDigest(subject: "A week of clear asks", intro: "You named a date for most items.",
                                    improved: ["You asked more questions in 1:1s."], toWork: ["Let Sam Carter finish before you answer."], focus: "Room in 1:1s"))
        try saveDigest("monthly", start: now.addingTimeInterval(-40 * day),
                       WeeklyDigest(subject: "November in review", intro: "A steady month.", improved: [], toWork: ["Close each meeting with the owners."], focus: "F"))
        let result = try XCTUnwrap(tools().exportWeekly())
        XCTAssertEqual(result.name, "Weekly review 2026-12-17")
        let d = try document(result)
        XCTAssertEqual(d.title, "Weekly review")
        XCTAssertEqual(d.subtitle, ["Written, not sent yet"])
        XCTAssertEqual(sections(d).count, 2)
        XCTAssertTrue(sections(d)[0].hasPrefix("Week of "), sections(d)[0])
        XCTAssertTrue(sections(d)[1].hasPrefix("Month of "), sections(d)[1])
        XCTAssertEqual(texts(d, .lead), ["A week of clear asks", "November in review"])
        // A group with nothing (the month's "What got better") is left out.
        XCTAssertEqual(subsections(d), ["What got better", "Try next", "Try next"])
        XCTAssertTrue(d.allText.contains("Let Sam Carter finish before you answer."))
        XCTAssertFalse(d.allText.contains("Room in 1:1s"), "the page does not show the email's focus line")
        ExportSamples.write(result, "weekly.pdf")
    }

    func testNoWeeklyReviewGivesNothing() {
        XCTAssertNil(tools().exportWeekly())
        XCTAssertNil(ChatTools(records: [], owner: owner, people: [], settings: ToolSettings(), now: now).exportWeekly())
    }

    // MARK: Goals

    /// A 1:1 with Sam `n` days before now, where the owner talked `share` of the time.
    private func call(_ id: String, daysAgo n: Double, share: Double) -> CallRecord {
        let start = now.addingTimeInterval(-n * day)
        var r = CallRecord(id: id, platform: .meet, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.calendarTitle = "Sam and Avery"
        r.speakerNames = ["me:A": owner, "them:A": "Sam Carter"]
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 100 * share, text: "What do you think we should do first?"),
                        Utterance(track: .them, speakerLabel: "A", start: 100 * share + 1, end: 101, text: "Here is how I see it.")]
        return r
    }

    private func around(_ level: Double, _ i: Int) -> Double { level + [0.03, -0.04, 0.01, -0.02, 0.04, -0.01, 0.02, -0.03][i % 8] }

    /// Ten 1:1s at about 65% before the goal, taken 34 days ago, and eight at about 50% since.
    private var oneOnOnes: [CallRecord] {
        (0..<10).map { call("b\($0)", daysAgo: 70 - Double($0) * 3.5, share: around(0.65, $0)) }
            + (0..<8).map { call("a\($0)", daysAgo: 32 - Double($0) * 3.5, share: around(0.50, $0 + 1)) }
    }

    private func measuredGoal(_ records: [CallRecord]) -> CoachFocus {
        let before = records.filter { $0.id.hasPrefix("b") }
        var focus = CoachFocus(plan: "In your 1:1s, talk less and let the other person lead.", why: "The target: 58% or less of the talk.",
                               metric: .talkShare, proposed: now.addingTimeInterval(-35 * day), skill: CoachSkill.roomInOneOnOnes.rawValue)
        // The owner's line runs 100 × share of the 101 seconds.
        focus.goal = CoachGoal(measure: .oneOnOneTalkShare, usual: MeetingAnalytics.Usual(before.map { $0.utterances[0].end / 100 })!,
                               from: before.first!.start, to: before.last!.start, target: 0.58)
        focus.status = .active
        focus.accepted = now.addingTimeInterval(-34 * day)
        focus.results = [FocusResult(callID: "a7", date: records.last!.start, outcome: .hit, evidence: "You talked 49% of this 1:1 with Sam.", at: 30)]
        return focus
    }

    private func finished(_ plan: String, _ status: CoachFocus.Status, accepted: Bool, days: Double) -> CoachFocus {
        var f = CoachFocus(plan: plan, why: "W", metric: nil, proposed: now.addingTimeInterval(-days * day))
        f.status = status
        f.accepted = accepted ? now.addingTimeInterval(-(days - 1) * day) : nil
        f.updated = now.addingTimeInterval(-(days - 5) * day)
        return f
    }

    func testGoalsHaveTheGoalItsChartFromGoalProgressAndEachCall() throws {
        let records = oneOnOnes
        var profile = CoachProfile()
        profile.foci = [finished("Name a date when you take an item", .learned, accepted: true, days: 120),
                        finished("Ask before you answer", .dismissed, accepted: true, days: 100),
                        finished("Summarize at the end", .dismissed, accepted: false, days: 90),
                        measuredGoal(records)]
        try profile.save(to: paths.coach)
        let t = tools(records)
        let result = try XCTUnwrap(t.exportGoals())
        XCTAssertEqual(result.name, "Goals 2026-12-17")
        let d = try document(result)
        XCTAssertEqual(d.title, "Goals")
        XCTAssertEqual(sections(d), ["Your goal", "Progress", "Call by call", "Learned", "Ended", "Not taken"])
        XCTAssertEqual(texts(d, .lead), ["In your 1:1s, talk less and let the other person lead."])
        XCTAssertTrue(texts(d, .body).contains { $0.hasPrefix("Target: 58% or less of the talk in your 1:1s.") }, "\(texts(d, .body))")

        let progress = try XCTUnwrap(GoalProgress(focus: profile.activeFocus!, facts: MeetingFactsCache().facts(for: records, owner: owner), now: now, people: t.filterPeople))
        let charts = d.blocks.compactMap { if case .charts(let c) = $0 { c } else { nil } }.flatMap { $0 }
        let chart = try XCTUnwrap(charts.first)
        XCTAssertEqual(chart.title, "Your talk share in 1:1s")
        XCTAssertEqual(chart.caption, progress.sentence + ".")
        XCTAssertEqual(chart.points.count, progress.series.points.count)
        XCTAssertEqual(chart.points.first?.value ?? 0, (progress.series.points.first?.value ?? 0) * 100, accuracy: 0.001)
        XCTAssertEqual(chart.line.count, progress.series.line.count)
        XCTAssertEqual(chart.unit, "%")
        XCTAssertNotNil(chart.band)
        XCTAssertEqual(d.tiles.first?.value, "58% or less")
        XCTAssertEqual(d.tiles.first?.label, "target")

        let lists = d.blocks.compactMap { if case .list(let items, _) = $0 { items } else { nil } }
        let calls = try XCTUnwrap(lists.first)
        XCTAssertEqual(calls.count, progress.since.count)
        XCTAssertTrue(calls[0].text.hasPrefix("You talked "), calls[0].text)
        XCTAssertTrue(["At the target", "Over the target"].contains(calls[0].detail ?? ""))
        XCTAssertEqual(lists[1].map(\.text), ["Name a date when you take an item"])
        XCTAssertTrue(lists[1][0].detail?.hasPrefix("Learned ") == true)
        XCTAssertEqual(lists[2].map(\.text), ["Ask before you answer"])
        XCTAssertEqual(lists[3].map(\.text), ["Summarize at the end"])
        XCTAssertTrue(lists[3][0].detail?.hasPrefix("Offered ") == true)
        ExportSamples.write(result, "goals.pdf")
    }

    func testAGoalWithNoNumberListsTheCoachsResults() throws {
        var focus = CoachFocus(plan: "Name a date when you take an item", why: "Items without dates slip.", metric: nil, proposed: now.addingTimeInterval(-9 * day))
        focus.status = .active
        focus.accepted = now.addingTimeInterval(-8 * day)
        focus.results = [FocusResult(callID: "c1", date: now.addingTimeInterval(-3 * day), outcome: .hit, evidence: "Said Friday.", at: 30),
                         FocusResult(callID: "c2", date: now.addingTimeInterval(-1 * day), outcome: .missed, evidence: "No day for the forecast.")]
        var profile = CoachProfile()
        profile.foci = [focus]
        try profile.save(to: paths.coach)
        let d = try document(tools().exportGoals())
        XCTAssertEqual(sections(d), ["Your goal", "Call by call"])
        XCTAssertTrue(texts(d, .secondary).contains("1 of 2 chances"), "\(texts(d, .secondary))")
        XCTAssertTrue(d.blocks.allSatisfy { if case .charts = $0 { false } else { true } }, "no chart without a number")
        let items = d.blocks.compactMap { if case .list(let items, _) = $0 { items } else { nil } }.flatMap { $0 }
        XCTAssertEqual(items.map(\.text), ["No day for the forecast.", "Said Friday."])
        XCTAssertEqual(items.map(\.detail), ["Missed", "Hit"])
    }

    func testAnOfferedGoalSaysWhyAndNoGoalGivesNothing() throws {
        XCTAssertNil(tools().exportGoals())
        var profile = CoachProfile()
        profile.foci = [CoachFocus(plan: "Ask one question before you answer", why: "You answered before the question ended.", metric: nil, proposed: now)]
        try profile.save(to: paths.coach)
        let d = try document(tools().exportGoals())
        XCTAssertEqual(sections(d), ["Offered goal"])
        XCTAssertTrue(texts(d, .body).contains("You answered before the question ended."))
    }

    // MARK: Chat

    private func meeting(_ id: String) -> CallRecord {
        var r = CallRecord(id: id, platform: .zoom, bundleID: "b", start: now.addingTimeInterval(-day), end: now.addingTimeInterval(-day + 1800), status: .written)
        r.calendarTitle = "Budget review"
        return r
    }

    private var answer: String {
        """
        ## What was agreed

        Sam Carter will send the **forecast** by [Friday](mossad://call/c1?t=410).

        - Hold the budget
        - Hire in March
          - only if the numbers hold
        1. First step

        > [06:50](mossad://call/c1?t=410) Sam Carter: When can we see the forecast?

        | Who | What |
        | --- | --- |
        | Sam Carter | Forecast |

        ---
        """
    }

    private func saveChat(callID: String?) throws -> Chat {
        var chat = Chat(title: "What did we agree on the budget?")
        chat.callID = callID
        var question = ChatMessage(role: .user, text: "What did we agree on the budget?")
        question.asked = now.addingTimeInterval(-3600)
        var reply = ChatMessage(role: .assistant, text: answer, steps: ["Reading Budget review"])
        var request = ChatActionRequest(.addTask)
        request.text = "Send the forecast"
        reply.actions = [ChatActionRecord(request: request, state: .done, summary: "Task added: Send the forecast", place: "mossad://tasks", date: now)]
        chat.messages = [question, reply, ChatMessage(role: .user, text: "And the hire?"), ChatMessage(role: .assistant, text: "March, if the numbers hold.")]
        try ChatStore(directory: paths.chats).save(chat)
        return chat
    }

    func testChatHasTheQuestionsAsSubsectionsAndTheAnswersAsBlocks() throws {
        let chat = try saveChat(callID: "c1")
        let result = try XCTUnwrap(tools([meeting("c1")]).exportChat(chat.id.uuidString))
        XCTAssertEqual(result.name, "Chat - What did we agree on the budget?")
        let d = try document(result)
        XCTAssertEqual(d.title, chat.title)
        XCTAssertTrue(d.subtitle.contains { $0.contains("Budget review") }, "\(d.subtitle)")
        XCTAssertEqual(subsections(d), ["What did we agree on the budget?", "And the hire?"])
        XCTAssertEqual(texts(d, .lead), ["What was agreed"])
        XCTAssertTrue(texts(d, .body).contains("Sam Carter will send the forecast by Friday."), "\(texts(d, .body))")
        let lists = d.blocks.compactMap { if case .list(let items, let m) = $0 { (items.map(\.text), m) } else { nil } }
        XCTAssertEqual(lists.first?.0, ["Hold the budget", "Hire in March", "only if the numbers hold"])
        XCTAssertEqual(lists.first?.1, .bullet)
        XCTAssertEqual(lists[1].1, .number)
        let quote = try XCTUnwrap(d.blocks.compactMap { if case .quote(let q) = $0 { q } else { nil } }.first)
        XCTAssertEqual(quote.text, "When can we see the forecast?")
        XCTAssertEqual(quote.by, "Sam Carter")
        XCTAssertEqual(quote.at, "06:50")
        let table = try XCTUnwrap(d.blocks.compactMap { if case .table(let t) = $0 { t } else { nil } }.first)
        XCTAssertEqual(table.columns.map(\.title), ["Who", "What"])
        XCTAssertEqual(table.rows, [[.text("Sam Carter"), .text("Forecast")]])
        XCTAssertTrue(texts(d, .secondary).contains("Done: Task added: Send the forecast"), "a receipt is one plain line")
        XCTAssertFalse(d.allText.contains { $0.contains("mossad://") || $0.contains("**") }, "no link and no mark")
        XCTAssertFalse(d.allText.contains("Reading Budget review"), "the lookups are not in the export")
        ExportSamples.write(result, "chat.pdf")
    }

    func testAChatWithNoMeetingExports() throws {
        let chat = try saveChat(callID: nil)
        XCTAssertNotNil(tools().exportChat(chat.id.uuidString))
    }

    func testAChatOfAMeetingThatLeftOrWasDeletedGivesNothing() throws {
        let chat = try saveChat(callID: "c1")
        XCTAssertNil(tools([meeting("c1")], leaving: ["c1"]).exportChat(chat.id.uuidString), "the meeting left for another profile")
        XCTAssertNil(tools([]).exportChat(chat.id.uuidString), "the meeting was deleted")
        XCTAssertNil(tools([meeting("c1")]).exportChat(UUID().uuidString))
        XCTAssertNil(tools([meeting("c1")]).exportChat("not an id"))
    }

    // MARK: The app's name

    func testNoExportNamesTheApp() throws {
        try saveDigest("weekly", start: now.addingTimeInterval(-10 * day),
                       WeeklyDigest(subject: "A week of clear asks", intro: "You named a date.", improved: ["More questions."], toWork: ["Pause."], focus: "F"))
        let records = oneOnOnes
        var profile = CoachProfile()
        profile.foci = [measuredGoal(records)]
        try profile.save(to: paths.coach)
        let chat = try saveChat(callID: "c1")
        let t = tools(records + [meeting("c1")])
        for result in [t.exportWeekly(), t.exportGoals(), t.exportChat(chat.id.uuidString)] {
            let r = try XCTUnwrap(result)
            guard case .document(let d) = r.content else { return XCTFail(r.name) }
            XCTAssertFalse(r.name.localizedCaseInsensitiveContains("mossad"), r.name)
            XCTAssertFalse(d.allText.contains { $0.localizedCaseInsensitiveContains("mossad") }, r.name)
            XCTAssertFalse(String(decoding: r.data(), as: UTF8.self).localizedCaseInsensitiveContains("mossad"), "\(r.name): the file's bytes and metadata")
        }
    }
}
