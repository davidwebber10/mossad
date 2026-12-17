import XCTest
@testable import MossadCore

/// The Recurring exports: the series report, its history, and the list, by the page's own rules.
final class ExportSeriesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var paths: Paths!

    private var people: [Person] {
        let owner = Person(id: PersonID(rawValue: "id-owner"), displayName: "Avery Webb", isOwner: true, origin: .owner, at: now)
        let sam = Person(id: PersonID(rawValue: "id-sam"), displayName: "Sam Carter", origin: .migration, at: now)
        let ana = Person(id: PersonID(rawValue: "id-ana"), displayName: "Ana Ruiz", origin: .migration, at: now)
        return [owner, sam, ana]
    }

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    /// `count` weekly meetings of one calendar series, the newest a week ago, each a little longer than planned.
    private func weekly(_ count: Int = 6, title: String = "Weekly sync", series: String = "g-weekly", prefix: String = "w",
                        offsetHours: Double = 0) -> [CallRecord] {
        (1...count).map { n in
            let start = now.addingTimeInterval(-Double(n) * 7 * 86_400 + offsetHours * 3600)
            let minutes = 30.0 + Double(n % 3) * 4
            var r = CallRecord(id: "\(prefix)\(n)", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(minutes * 60), status: .written)
            r.calendarTitle = title
            r.calendarSeriesID = series
            r.plannedStart = start
            r.plannedEnd = start.addingTimeInterval(1800)
            r.attendees = ["Sam Carter", "Ana Ruiz"]
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter", "them:B": "Ana Ruiz"]
            r.speakerPeople = ["me:A": "id-owner", "them:A": "id-sam", "them:B": "id-ana"]
            r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 500, text: "Let us go through the roadmap. Where are we?"),
                            Utterance(track: .them, speakerLabel: "A", start: 500, end: 1100, text: "The roadmap slips a week."),
                            Utterance(track: .them, speakerLabel: "B", start: 1100, end: 1700, text: "The design is ready for review.")]
            r.decisions = [Decision(text: "Ship the beta in March"), Decision(text: "We still need to decide on pricing")]
            r.actionItems = [ActionItem(owner: "Sam Carter", task: "Draft the launch plan", ownerID: "id-sam")]
            r.headline = "Roadmap review \(n)"
            r.summary = "The roadmap."
            return r
        }
    }

    private func tools(_ records: [CallRecord]? = nil) -> ChatTools {
        ChatTools(records: records ?? weekly(), owner: "Avery Webb", paths: paths, people: people, settings: ToolSettings(), now: now)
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

    private func saveCalendar(_ title: String = "Weekly sync", series: String = "g-weekly") throws {
        var e = CalendarEventInfo(title: title, start: now.addingTimeInterval(86_400), end: now.addingTimeInterval(86_400 + 1800),
                                  attendees: ["Sam Carter", "Ana Ruiz", "Avery Webb"], text: "https://meet.google.com/abc-defg-hij", isAllDay: false)
        e.seriesID = series
        e.isRecurring = true
        try CalendarSnapshot([e], saved: now.addingTimeInterval(-600)).save(to: paths.calendar)
    }

    private func seriesID(_ t: ChatTools) throws -> String { try XCTUnwrap(t.catalog(now: now).all.first).id }

    // MARK: The report

    func testTheReportHasTheBandTheLineAndThePagesGroupsInOrder() throws {
        let t = tools()
        let id = try seriesID(t)
        var book = NextTimeBook()
        let series = try XCTUnwrap(t.catalog(now: now).all.first)
        _ = book.add("Ask about the beta date", series: series, at: now)
        let done = try XCTUnwrap(book.add("Confirm the budget", series: series, at: now.addingTimeInterval(-20 * 86_400)))
        book.update(done.id, at: now) { $0.done = NextTimePoint.Discussed(callID: "w1", at: 300, quote: "The budget holds", date: now.addingTimeInterval(-7 * 86_400), byOwner: false) }
        try book.save(to: paths.nextTime)

        let result = t.export(ExportRequest(kind: .seriesReport, item: id))
        XCTAssertEqual(result?.name, "Weekly sync - Series report")
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Recurring meeting")
        XCTAssertEqual(d.title, "Weekly sync")
        XCTAssertEqual(d.tiles.first?.label, "Meetings")
        XCTAssertEqual(d.tiles.first?.value, "6")
        XCTAssertTrue(d.tiles.contains { $0.label == "Usual length" }, "\(d.tiles)")
        XCTAssertTrue(d.tiles.contains { $0.label == "Runs over" && $0.value.hasSuffix("of 6") }, "\(d.tiles)")
        XCTAssertEqual(sections(d), ["Next time", "History", "People", "Stats", "Open items"])

        let report = SeriesReport(series: series, records: t.records, commitments: nil, owner: t.ownerIdentity, directory: t.fullDirectory,
                                  ownerEmails: [""])
        let line = try XCTUnwrap(report.line)
        XCTAssertTrue(d.blocks.contains(.text(line, .lead)), "the series' one line as the lead")
        XCTAssertTrue(d.blocks.contains(.tags(["Sam Carter", "Ana Ruiz"])) || d.blocks.contains(.tags(["Ana Ruiz", "Sam Carter"])))

        let lists = d.blocks.compactMap { b -> ([ExportItem], ExportMarker)? in if case .list(let i, let m) = b { (i, m) } else { nil } }
        XCTAssertTrue(lists.contains { $0.1 == .check && $0.0.contains { $0.text == "Ask about the beta date" && !$0.done } }, "\(lists)")
        XCTAssertTrue(lists.contains { $0.1 == .check && $0.0.contains { $0.text == "Confirm the budget" && $0.done } }, "\(lists)")
        XCTAssertTrue(d.allText.contains("Draft the launch plan"), "the others' items of the last meeting are open items")

        let history = try XCTUnwrap(d.blocks.compactMap { b -> ExportTable? in if case .table(let t) = b { t } else { nil } }.first)
        XCTAssertEqual(history.rows.count, 6)
        XCTAssertEqual(history.rows.first?.first, .date(now.addingTimeInterval(-7 * 86_400)), "newest first, as the tab")

        let bars = d.blocks.compactMap { b -> [ExportBar]? in if case .bars(let b) = b { b } else { nil } }.flatMap { $0 }
        XCTAssertTrue(bars.contains { $0.label == "Sam Carter" && $0.value == "6 of 6" }, "a short value: \(bars)")
        XCTAssertFalse(bars.contains { $0.value.contains("·") }, "the talk share is not in the came bar: \(bars)")
        XCTAssertFalse(d.allText.contains { $0.contains("meet.google.com") }, "no link")
        ExportSamples.write(try XCTUnwrap(result), "series-report-small.pdf")
    }

    func testTheSkippedLineNeverNamesTheApp() throws {
        for records in [weekly(6), weekly(6).filter { $0.id != "w3" }] {
            let t = tools(records)
            let d = try document(t.export(ExportRequest(kind: .seriesReport, item: try seriesID(t))))
            let facts = d.blocks.compactMap { if case .facts(let f) = $0 { f } else { nil } }.flatMap { $0 }
            let skipped = try XCTUnwrap(facts.first { $0.label == "Skipped" }, "\(facts)")
            XCTAssertFalse(skipped.value.contains("Mossad"), skipped.value)
            XCTAssertFalse(d.allText.contains { $0.contains("Mossad") })
        }
        let t = tools()
        let d = try document(t.export(ExportRequest(kind: .seriesReport, item: try seriesID(t))))
        let facts = d.blocks.compactMap { if case .facts(let f) = $0 { f } else { nil } }.flatMap { $0 }
        XCTAssertTrue(facts.contains { $0.value.hasPrefix("Every meeting was recorded (") }, "\(facts)")
    }

    func testTheNextDateComesOnlyFromTheCalendarSnapshot() throws {
        let t = tools()
        let id = try seriesID(t)
        let without = try document(t.export(ExportRequest(kind: .seriesReport, item: id)))
        XCTAssertFalse(without.allText.contains { $0.hasPrefix("Next:") }, "\(without.subtitle)")

        try saveCalendar()
        let t2 = tools()
        let with = try document(t2.export(ExportRequest(kind: .seriesReport, item: try seriesID(t2))))
        XCTAssertTrue(with.subtitle.contains { $0.hasPrefix("Next:") }, "\(with.subtitle)")
    }

    func testASeriesThatIsGoneGivesNothing() {
        let t = tools()
        XCTAssertNil(t.export(ExportRequest(kind: .seriesReport, item: "cal:gone")))
        XCTAssertNil(t.export(ExportRequest(kind: .seriesHistory, item: "cal:gone")))
    }

    func testAnEmptyGroupIsLeftOut() throws {
        // One meeting with no decision or item, no points: no Open items, no Next time.
        var records = weekly(2)
        for i in records.indices { records[i].decisions = []; records[i].actionItems = [] }
        let t = tools(records)
        let d = try document(t.export(ExportRequest(kind: .seriesReport, item: try seriesID(t))))
        XCTAssertFalse(sections(d).contains("Open items"), "\(sections(d))")
        XCTAssertFalse(sections(d).contains("Next time"), "\(sections(d))")
        XCTAssertTrue(sections(d).contains("History"))
    }

    // MARK: The history

    func testTheHistoryIsOneRowPerMeetingWithTypedCells() throws {
        let t = tools()
        let result = t.export(ExportRequest(kind: .seriesHistory, item: try seriesID(t)))
        XCTAssertEqual(result?.name, "Weekly sync - History")
        let table = try table(result)
        XCTAssertEqual(table.rows.count, 6)
        let titles = table.columns.map(\.title)
        XCTAssertEqual(titles.prefix(3), ["Start", "Title", "Headline"])
        let first = try XCTUnwrap(table.rows.first)
        XCTAssertEqual(first[0], .dateTime(now.addingTimeInterval(-7 * 86_400)))
        XCTAssertEqual(first[2], .text("Roadmap review 1"))
        let minutes = try XCTUnwrap(titles.firstIndex(of: "Minutes"))
        XCTAssertEqual(first[minutes], .number(34, decimals: 0))
        let decisions = try XCTUnwrap(titles.firstIndex(of: "Decisions"))
        XCTAssertEqual(first[decisions], .number(2, decimals: 0))
    }

    func testAShareThatIsNotKnownIsAnEmptyCell() throws {
        var records = weekly(3)
        for i in records.indices { records[i].utterances = records[i].utterances.filter { $0.track == .them } }
        let t = tools(records)
        let table = try table(t.export(ExportRequest(kind: .seriesHistory, item: try seriesID(t))))
        let share = try XCTUnwrap(table.columns.firstIndex { $0.title.hasPrefix("Your talk share") })
        XCTAssertTrue(table.rows.allSatisfy { $0[share] == .empty || $0[share] == .number(0, decimals: 1) }, "\(table.rows.map { $0[share] })")
    }

    // MARK: The list

    func testTheListKeepsTheOrderOfTheIdsAndLeavesOutOneThatIsGone() throws {
        let records = weekly(4) + weekly(4, title: "Design review", series: "g-design", prefix: "d", offsetHours: 3)
        let t = tools(records)
        let all = t.catalog(now: now).all
        XCTAssertEqual(all.count, 2)
        let design = try XCTUnwrap(all.first { $0.title == "Design review" }), sync = try XCTUnwrap(all.first { $0.title == "Weekly sync" })

        let result = t.export(ExportRequest(kind: .seriesList, listed: [sync.id, "cal:gone", design.id]))
        XCTAssertEqual(result?.name, "Recurring meetings " + ExportSeriesTests.day(now))
        let table = try table(result)
        XCTAssertEqual(table.rows.map { $0[0] }, [.text("Weekly sync"), .text("Design review")])
        let reversed = try self.table(t.export(ExportRequest(kind: .seriesList, listed: [design.id, sync.id])))
        XCTAssertEqual(reversed.rows.map { $0[0] }, [.text("Design review"), .text("Weekly sync")])
        let whole = try self.table(t.export(ExportRequest(kind: .seriesList)))
        XCTAssertEqual(whole.rows.count, 2)
        let meetings = try XCTUnwrap(table.columns.firstIndex { $0.title == "Meetings" })
        XCTAssertEqual(table.rows[0][meetings], .number(4, decimals: 0))
        let next = try XCTUnwrap(table.columns.firstIndex { $0.title == "Next" })
        XCTAssertEqual(table.rows[0][next], .empty, "no calendar, no next date")
        XCTAssertNil(t.export(ExportRequest(kind: .seriesList, listed: ["cal:gone"])))
    }

    func testOpenPointsAreEmptyWhenThePointsBookDoesNotRead() throws {
        let t = tools()
        let known = try table(t.export(ExportRequest(kind: .seriesList)))
        let column = try XCTUnwrap(known.columns.firstIndex { $0.title == "Open points" })
        XCTAssertEqual(known.rows[0][column], .number(0, decimals: 0), "no book yet: no points, known")
        try FileManager.default.createDirectory(at: paths.nextTime, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: paths.nextTime.appendingPathComponent(NextTimeBook.fileName))
        let unknown = try table(t.export(ExportRequest(kind: .seriesList)))
        XCTAssertEqual(unknown.rows[0][column], .empty, "a book that does not read: not known, never 0")
    }

    // MARK: A sample

    func testASampleOfARichSeries() throws {
        try saveCalendar()
        let t = tools(weekly(14))
        let series = try XCTUnwrap(t.catalog(now: now).all.first)
        var book = NextTimeBook()
        _ = book.add("Ask about the beta date", series: series, at: now)
        _ = book.add("Agree on the pricing page", series: series, at: now)
        try book.save(to: paths.nextTime)
        let result = try XCTUnwrap(t.export(ExportRequest(kind: .seriesReport, item: series.id)))
        ExportSamples.write(result, "series-report.pdf")
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
