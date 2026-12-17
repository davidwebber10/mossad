import XCTest
@testable import MossadCore

/// The Analytics exports: the page for a period, with its four charts from `CommunicationTrends`, and its meetings
/// as rows from `MeetingFacts`.
final class ExportAnalyticsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var paths: Paths!

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    /// A meeting `daysAgo` before now, 30 minutes long, with the owner's share of the talk, questions, and cut-ins.
    /// `others` people besides the owner speak; every line is on its own track pair, so cut-ins can be measured.
    private func meeting(_ id: String, daysAgo: Double, share: Double = 0.4, questions: Int = 2, cutIns: Int = 0, others: Int = 2,
                         title: String = "Product review", pace: Int = 140) -> CallRecord {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.calendarTitle = title
        var names = ["me:A": "Avery Webb"]
        let voices = ["Sam Carter", "Ana Ruiz", "Dana Lee"].prefix(others)
        for (i, n) in voices.enumerated() { names["them:\(Character(UnicodeScalar(65 + i)!))"] = n }
        r.speakerNames = names
        let turns = 6
        let mine = 1800 * share / Double(turns), theirs = 1800 * (1 - share) / Double(turns)
        func words(_ seconds: Double, ask: Bool) -> String {
            let n = max(4, Int(seconds / 60 * Double(pace)))
            return Array(repeating: "roadmap", count: n).joined(separator: " ") + (ask ? " Is that ready?" : ".")
        }
        var t = 0.0
        var lines: [Utterance] = []
        for i in 0..<turns {
            let label = String(Character(UnicodeScalar(65 + i % max(others, 1))!))
            lines.append(Utterance(track: .them, speakerLabel: label, start: t, end: t + theirs, text: words(theirs, ask: false)))
            t += theirs
            // A cut-in: the owner starts 10 s before the other stops and holds the floor after.
            let lead = i < cutIns ? 10.0 : 0
            lines.append(Utterance(track: .me, speakerLabel: "A", start: t - lead, end: t + mine, text: words(mine, ask: i < questions)))
            t += mine
        }
        // Word times, so the cut-ins count, as they do for a recording on the Mac.
        r.utterances = lines.map { u in
            var u = u
            let tokens = u.text.split(separator: " ").map(String.init)
            let step = (u.end - u.start) / Double(tokens.count)
            u.words = tokens.enumerated().map { Word(text: $1, start: u.start + Double($0) * step, end: u.start + Double($0 + 1) * step) }
            return u
        }
        r.decisions = [Decision(text: "Hold the budget")]
        r.actionItems = [ActionItem(owner: "Sam Carter", task: "Send the forecast")]
        r.summary = "The budget holds."
        r.tags = ["Budget", "Roadmap"]
        r.kind = "Review"
        return r
    }

    private func tools(_ records: [CallRecord]) -> ChatTools {
        ChatTools(records: records, owner: "Avery Webb", paths: paths, people: [], settings: ToolSettings(), now: now)
    }

    private func document(_ result: ExportResult?, file: StaticString = #filePath, line: UInt = #line) throws -> ExportDocument {
        guard case .document(let d)? = result?.content else { XCTFail("no document", file: file, line: line); throw XCTSkip() }
        return d
    }

    private func table(_ result: ExportResult?, file: StaticString = #filePath, line: UInt = #line) throws -> ExportTable {
        guard case .table(let t)? = result?.content else { XCTFail("no table", file: file, line: line); throw XCTSkip() }
        return t
    }

    private func sections(_ d: ExportDocument) -> [String] {
        d.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
    }

    private func charts(_ d: ExportDocument) -> [ExportChart] {
        d.blocks.compactMap { if case .charts(let c) = $0 { c } else { nil } }.flatMap { $0 }
    }

    /// 45 group meetings over 90 days, the owner's share falling and questions rising.
    private func history(count: Int = 45, days: Double = 88) -> [CallRecord] {
        (0..<count).map { i in
            let ago = days * Double(count - i) / Double(count)
            let f = Double(i) / Double(count - 1)
            return meeting("m\(i)", daysAgo: ago, share: 0.55 - 0.25 * f + (i % 3 == 0 ? 0.04 : 0), questions: 1 + i % 4 + Int(f * 2),
                           cutIns: i % 3, others: 2, title: i % 2 == 0 ? "Product review" : "Weekly sync", pace: 130 + (i * 7) % 40)
        }
    }

    private var ninetyDays: DateInterval { DateInterval(start: now.addingTimeInterval(-90 * 86_400), end: now) }

    // MARK: The report

    func testTheReportFollowsThePagesGroupsInOrder() throws {
        let records = history()
        UsageLog(directory: paths.usage).record(UsageEvent(date: now.addingTimeInterval(-86_400), callID: "m44", service: .claude, purpose: .summary,
                                                           model: "claude-sonnet", inputTokens: 40_000, outputTokens: 2_000))
        let result = tools(records).export(ExportRequest(kind: .analyticsReport, period: ninetyDays))
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Analytics")
        XCTAssertEqual(sections(d), ["Your time", "Your week", "What you meet about", "Who you meet with", "How you communicate", "Outcomes", "Costs"])
        XCTAssertEqual(d.tiles.map(\.label), ["Time in calls", "Calls", "Scheduled", "Your talk share"])
        XCTAssertEqual(d.tiles[1].value, "45")

        let report = AnalyticsReport(records: tools(records).records, usage: [], owner: "Avery Webb", interval: ninetyDays)
        XCTAssertTrue(d.blocks.contains(.text(AnalyticsFindings.time(report), .lead)), "each group opens with the page's finding")
        let bars = d.blocks.compactMap { if case .bars(let b) = $0 { b } else { nil } }.flatMap { $0 }
        XCTAssertTrue(bars.contains { $0.label == "Budget" }, "topics as bars")
        let people = try XCTUnwrap(d.blocks.compactMap { if case .table(let t) = $0 { t } else { nil } }.first)
        XCTAssertEqual(people.columns.map(\.title), ["Name", "Calls", "Time", "Share of time", "Talk balance", "Last met"])
        XCTAssertTrue(people.columns.allSatisfy { $0.title.count <= 13 }, "short headers, so none is cut")
        XCTAssertTrue(people.rows.contains { $0.first == .text("Sam Carter") })
        XCTAssertFalse(d.allText.contains { $0.localizedCaseInsensitiveContains("mossad") }, "no app name")
    }

    func testTheFourChartsComeFromCommunicationTrends() throws {
        let t = tools(history())
        let d = try document(t.export(ExportRequest(kind: .analyticsReport, period: ninetyDays)))
        let trends = CommunicationTrends(facts: MeetingFactsCache().facts(for: t.records, owner: "Avery Webb"), interval: ninetyDays)
        let series = trends.series(.all).filter { !$0.points.isEmpty }
        let made = charts(d)
        XCTAssertEqual(made.map(\.title), series.map { CommunicationTrends.title($0.metric) })
        XCTAssertEqual(made.count, 4, "talk share, questions, cut-ins, and pace")
        for (chart, s) in zip(made, series) {
            XCTAssertEqual(chart.points.count, s.points.count)
            XCTAssertEqual(chart.points.map(\.date), chart.points.map(\.date).sorted(), "points in date order")
            XCTAssertEqual(chart.line.map(\.date), s.line.map(\.date))
            XCTAssertEqual(chart.caption?.hasPrefix(s.sentence), true, "the trend's sentence as the caption")
            if let band = s.usual {
                let scale = s.metric == .talkShare ? 100.0 : 1
                XCTAssertEqual(chart.band?.lowerBound ?? -1, band.low * scale, accuracy: 0.0001)
                XCTAssertEqual(chart.band?.upperBound ?? -1, band.high * scale, accuracy: 0.0001)
            }
        }
        let share = try XCTUnwrap(made.first)
        XCTAssertEqual(share.unit, "%")
        XCTAssertTrue(share.points.allSatisfy { $0.value > 1 && $0.value < 100 }, "a share as a percent")
    }

    func testNoPeriodIsTheLast30DaysAndAPeriodWithNoMeetingGivesNothing() throws {
        let records = [meeting("new", daysAgo: 3), meeting("old", daysAgo: 60)]
        let t = tools(records)
        let d = try document(t.export(ExportRequest(kind: .analyticsReport)))
        XCTAssertEqual(d.tiles[1].value, "1", "only the meeting of the last 30 days")
        let range = AnalyticsRange.last30Days.interval(now: now)
        let name = try XCTUnwrap(t.export(ExportRequest(kind: .analyticsReport))?.name)
        XCTAssertEqual(name, "Analytics \(day(range.start)) to \(day(range.end))")

        let empty = DateInterval(start: now.addingTimeInterval(-50 * 86_400), end: now.addingTimeInterval(-40 * 86_400))
        XCTAssertNil(t.export(ExportRequest(kind: .analyticsReport, period: empty)))
        XCTAssertNil(t.export(ExportRequest(kind: .analyticsMeetings, period: empty)))

        var silent = meeting("silent", daysAgo: 2)
        silent.utterances = []
        let quiet = try document(tools([silent]).export(ExportRequest(kind: .analyticsReport)))
        XCTAssertFalse(quiet.tiles.contains { $0.label == "Your talk share" }, "a share that is not known is left out")
        XCTAssertFalse(quiet.allText.contains { $0.contains("–") }, "never a dash for a value that is not known")
    }

    // MARK: The meetings

    func testTheMeetingsAreOneRowEachWithTheOwnersNumbers() throws {
        var notKnown = meeting("quiet", daysAgo: 2)
        notKnown.utterances = notKnown.utterances.filter { $0.track == .them }
        let records = [meeting("a", daysAgo: 5, share: 0.5, questions: 3, cutIns: 1), notKnown]
        let result = tools(records).export(ExportRequest(kind: .analyticsMeetings, period: ninetyDays))
        XCTAssertEqual(result?.name, "Meetings \(day(ninetyDays.start)) to \(day(ninetyDays.end))")
        let table = try table(result)
        let titles = table.columns.map(\.title)
        XCTAssertEqual(Array(titles.prefix(4)), ["Date", "Title", "Minutes", "People"])
        for column in ["Your talk share %", "Questions an hour", "Cut-ins an hour", "Pace (words a minute)"] {
            XCTAssertTrue(titles.contains(column), "\(column) in \(titles)")
        }
        XCTAssertFalse(titles.contains { $0.hasPrefix("Coach rating") }, "the coach's rating is not a number of this table")
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[0][0], .dateTime(now.addingTimeInterval(-5 * 86_400)), "oldest first, as the period reads")
        let share = try XCTUnwrap(titles.firstIndex(of: "Your talk share %"))
        let questions = try XCTUnwrap(titles.firstIndex(of: "Questions an hour"))
        XCTAssertEqual(table.rows[0][questions], .number(6, decimals: 1), "3 questions in half an hour")
        guard case .number(let s, _) = table.rows[0][share] else { return XCTFail("\(table.rows[0][share])") }
        XCTAssertEqual(s, 50, accuracy: 2)
        XCTAssertEqual(table.rows[1][share], .empty, "the owner did not speak: not known, never 0")
        XCTAssertEqual(table.rows[1][questions], .empty)
    }

    // MARK: A sample

    func testASampleOfARichPeriod() throws {
        var records = history(count: 48)
        // Some 1:1s among the groups, so the charts of a share follow each size.
        for i in stride(from: 1, to: records.count, by: 5) {
            records[i] = meeting("o\(i)", daysAgo: 88 * Double(48 - i) / 48, share: 0.5 - Double(i) * 0.003, questions: 2, cutIns: 1, others: 1,
                                 title: "Sam and Avery")
        }
        UsageLog(directory: paths.usage).record(UsageEvent(date: now.addingTimeInterval(-86_400), callID: "m40", service: .assemblyai, purpose: .transcription,
                                                           model: nil, audioSeconds: 1800))
        let t = tools(records)
        let result = try XCTUnwrap(t.export(ExportRequest(kind: .analyticsReport, period: ninetyDays)))
        XCTAssertGreaterThanOrEqual(charts(try document(result)).count, 3)
        ExportSamples.write(result, "analytics-report.pdf")
    }

    private func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
