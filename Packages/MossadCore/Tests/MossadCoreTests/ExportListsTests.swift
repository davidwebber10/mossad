import XCTest
@testable import MossadCore

/// The exports of the Tasks, Bookmarks, and Shares pages: the page's own groups and words, never an empty group,
/// and never a share's token, link, or PIN.
final class ExportListsTests: XCTestCase {
    /// Dec 17, 2026 at noon, here.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
    private let day: TimeInterval = 86_400
    private var paths: Paths!

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    private func tools(_ records: [CallRecord] = [], leaving: Set<String>? = nil) -> ChatTools {
        ChatTools(records: records, owner: "Avery Webb", paths: paths, people: [], settings: ToolSettings(), now: now, leaving: leaving)
    }

    private func blocks(_ result: ExportResult?) throws -> ExportDocument {
        guard case .document(let d) = try XCTUnwrap(result).content else { throw XCTSkip("not a document") }
        return d
    }

    private func table(_ result: ExportResult?) throws -> ExportTable {
        guard case .table(let t) = try XCTUnwrap(result).content else { throw XCTSkip("not a table") }
        return t
    }

    // MARK: Tasks

    private func task(_ text: String, to: String?, meeting: String? = "Budget review", due: Double? = nil, done: Double? = nil, made: Double = -5) -> Commitment {
        var c = Commitment(text: text, to: to, callID: meeting.map { _ in "c1" }, callTitle: meeting, madeAt: now.addingTimeInterval(made * day),
                           quote: meeting == nil ? nil : "I will \(text.lowercased()).", due: due.map { Calendar.current.startOfDay(for: now.addingTimeInterval($0 * day)) },
                           created: now.addingTimeInterval(made * day))
        c.done = done.map { now.addingTimeInterval($0 * day) }
        return c
    }

    private func saveTasks(_ list: [Commitment]) throws {
        var book = CommitmentBook()
        book.items = list
        try book.save(to: paths.commitments)
    }

    private var richTasks: [Commitment] {
        var gone = task("Old promise", to: "Sam Carter")
        gone.deleted = true
        return [
            task("Send the forecast", to: "Sam Carter", due: -3),
            task("Book the room", to: "Ana Ruiz", due: 0),
            task("Share the slides", to: "Ana Ruiz", due: 3),
            task("Write the plan", to: nil, meeting: nil, due: 20),
            task("Call the vendor", to: "Ana Ruiz"),
            task("Check the numbers", to: "Ana Ruiz"),
            task("Read the brief", to: "Sam Carter"),
            task("Tidy the notes", to: nil),
            task("Draft the agenda", to: "Sam Carter", done: -1),
            gone,
        ]
    }

    func testTasksPDFHasThePagesGroupsInOrderAndTheFigures() throws {
        try saveTasks(richTasks)
        let result = try XCTUnwrap(tools(bookmarked).exportTasks(table: false))
        XCTAssertEqual(result.name, "Tasks 2026-12-17")
        let doc = try blocks(result)
        XCTAssertEqual(doc.title, "Tasks")
        XCTAssertEqual(doc.subtitle, ["8 open · 1 overdue"])
        XCTAssertEqual(doc.tiles.map(\.label), ["open", "overdue", "done"])
        XCTAssertEqual(doc.tiles.map(\.value), ["8", "1", "1"])
        let sections = doc.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
        XCTAssertEqual(sections, ["Overdue", "Today", "Next 7 days", "Later", "No date", "Done"])
        // No date is grouped by the person, the most first, then no one named.
        let subsections = doc.blocks.compactMap { if case .subsection(let s) = $0 { s } else { nil } }
        XCTAssertEqual(subsections, ["Ana Ruiz", "Sam Carter", "No one named"])
        let lists = doc.blocks.compactMap { if case .list(let items, let marker) = $0 { (items, marker) } else { nil } }
        XCTAssertTrue(lists.allSatisfy { $0.1 == .check })
        let overdue = try XCTUnwrap(lists.first?.0.first)
        XCTAssertEqual(overdue.text, "Send the forecast")
        XCTAssertEqual(overdue.trailing, "3 days late")
        XCTAssertTrue(overdue.detail?.hasPrefix("Sam Carter · Budget review, ") == true, overdue.detail ?? "")
        XCTAssertEqual(lists[1].0.first?.trailing, "Today")
        let added = try XCTUnwrap(lists.flatMap(\.0).first { $0.text == "Write the plan" })
        XCTAssertTrue(added.detail?.hasPrefix("Added ") == true, "one added by hand says so")
        // Under the person's heading the person is not said again.
        let vendor = try XCTUnwrap(lists.flatMap(\.0).first { $0.text == "Call the vendor" })
        XCTAssertFalse(vendor.detail?.contains("Ana Ruiz") ?? true)
        let done = try XCTUnwrap(lists.last?.0.first)
        XCTAssertTrue(done.done)
        XCTAssertTrue(done.trailing?.hasPrefix("Done ") == true)
        XCTAssertFalse(doc.allText.contains { $0.contains("Old promise") }, "a deleted task is not on the page")
        ExportSamples.write(result, "tasks.pdf")
    }

    func testTasksLeaveOutAGroupWithNothing() throws {
        try saveTasks([task("Read the brief", to: "Sam Carter")])
        let doc = try blocks(tools(bookmarked).exportTasks(table: false))
        let sections = doc.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
        XCTAssertEqual(sections, ["No date"])
        XCTAssertEqual(doc.tiles.map(\.value), ["1", "0", "0"])
    }

    func testTasksCSVHasOneRowEachInThePagesOrder() throws {
        try saveTasks(richTasks)
        let result = try XCTUnwrap(tools(bookmarked).exportTasks(table: true))
        XCTAssertEqual(result.name, "Tasks 2026-12-17")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Task", "Group", "To", "Meeting", "Said on", "Due", "Done", "Quote"])
        XCTAssertEqual(t.rows.count, 9)
        XCTAssertEqual(t.rows.first?[0], .text("Send the forecast"))
        XCTAssertEqual(t.rows.first?[1], .text("Overdue"))
        XCTAssertEqual(t.rows.first?[5], .date(Calendar.current.startOfDay(for: now.addingTimeInterval(-3 * day))))
        XCTAssertEqual(t.rows.first?[6], .empty, "not done is an empty cell")
        let added = try XCTUnwrap(t.rows.first { $0[0] == .text("Write the plan") })
        XCTAssertEqual(added[2], .empty)
        XCTAssertEqual(added[3], .empty)
        XCTAssertEqual(t.rows.last?[1], .text("Done"))
    }

    func testNoTasksGiveNothing() throws {
        XCTAssertNil(tools().exportTasks(table: false))
        XCTAssertNil(tools().exportTasks(table: true))
        var gone = task("Gone", to: nil)
        gone.deleted = true
        try saveTasks([gone])
        XCTAssertNil(tools().exportTasks(table: false))
    }

    func testTasksOfAMeetingThatIsGoneAreLeftOut() throws {
        try saveTasks(richTasks)
        let t = tools(bookmarked, leaving: ["c1"])
        let rows = try table(t.exportTasks(table: true)).rows
        XCTAssertEqual(rows.map { $0[0] }, [.text("Write the plan")], "a task of no call stays; one of a meeting that left goes")
        let doc = try blocks(t.exportTasks(table: false))
        XCTAssertFalse(doc.allText.contains("Send the forecast"))
        XCTAssertTrue(doc.allText.contains("Write the plan"))
    }

    // MARK: Bookmarks

    private func meeting(_ id: String, title: String, days: Double, marks: [(TimeInterval, String?)]) -> CallRecord {
        let start = now.addingTimeInterval(-days * day)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.calendarTitle = title
        r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 300, text: "Let me look at the numbers first."),
                        Utterance(track: .them, speakerLabel: "A", start: 300, end: 900, text: "When can we see the forecast?")]
        r.markers = marks.map { TranscriptMarker(offset: $0.0, text: "Bookmark", isBookmark: true, note: $0.1) }
        return r
    }

    private var bookmarked: [CallRecord] {
        [meeting("c1", title: "Budget review", days: 3, marks: [(410, "Forecast date"), (120, nil)]),
         meeting("c2", title: "Weekly sync", days: 1, marks: [(600, "Ask about the hire")]),
         meeting("c3", title: "No marks", days: 2, marks: [])]
    }

    func testBookmarksPDFGroupsByMeetingNewestFirstWithWhatWasSaid() throws {
        let result = try XCTUnwrap(tools(bookmarked).exportBookmarks(table: false))
        XCTAssertEqual(result.name, "Bookmarks 2026-12-17")
        let doc = try blocks(result)
        XCTAssertEqual(doc.subtitle, ["3 bookmarks in 2 meetings"])
        XCTAssertEqual(doc.tiles.map(\.value), ["3", "2"])
        let subsections = doc.blocks.compactMap { if case .subsection(let s) = $0 { s } else { nil } }
        XCTAssertEqual(subsections, ["Weekly sync", "Budget review"])
        let items = doc.blocks.compactMap { if case .list(let items, _) = $0 { items } else { nil } }.flatMap { $0 }
        XCTAssertEqual(items.map(\.text), ["Ask about the hire", "No note", "Forecast date"])
        XCTAssertEqual(items.last?.trailing, "6:50")
        let quotes = doc.blocks.compactMap { if case .quote(let q) = $0 { q } else { nil } }
        XCTAssertEqual(quotes.count, 3)
        XCTAssertEqual(quotes.last?.text, "When can we see the forecast?")
        XCTAssertEqual(quotes.last?.by, "Sam Carter")
        ExportSamples.write(result, "bookmarks.pdf")
    }

    func testBookmarksCSVHasTheMomentTheNoteAndTheLine() throws {
        let t = try table(tools(bookmarked).exportBookmarks(table: true))
        XCTAssertEqual(t.columns.map(\.title), ["Meeting", "Meeting start", "Bookmark time", "At", "Seconds", "Note", "Speaker", "What was said"])
        XCTAssertEqual(t.rows.count, 3)
        let last = try XCTUnwrap(t.rows.last)
        XCTAssertEqual(last[0], .text("Budget review"))
        XCTAssertEqual(last[1], .dateTime(bookmarked[0].start))
        XCTAssertEqual(last[3], .text("6:50"))
        XCTAssertEqual(last[4], .number(410, decimals: 0))
        XCTAssertEqual(last[5], .text("Forecast date"))
        XCTAssertEqual(last[7], .text("When can we see the forecast?"))
        XCTAssertEqual(t.rows[1][5], .empty, "no note is an empty cell")
    }

    func testBookmarksOfAMeetingThatLeftAreNotThereAndNoneGiveNothing() throws {
        let t = try table(tools(bookmarked, leaving: ["c2"]).exportBookmarks(table: true))
        XCTAssertFalse(t.rows.contains { $0[0] == .text("Weekly sync") })
        XCTAssertNil(tools([bookmarked[2]]).exportBookmarks(table: false))
        XCTAssertNil(tools().exportBookmarks(table: true))
    }

    // MARK: Shares

    private func saveShares(_ links: [MeetingLink]) throws {
        try FileManager.default.createDirectory(at: paths.shares, withIntermediateDirectories: true)
        try JSONEncoder.callRecord.encode(ShareBook(links: links)).write(to: paths.shares.appendingPathComponent(ShareBook.fileName))
    }

    func testSharesCSVNeverHasTheTokenTheLinkOrThePIN() throws {
        var pinned = MeetingLink(token: "tok-SECRET-123", callID: "c1", title: "Budget review", options: ShareOptions(),
                                 created: now.addingTimeInterval(-2 * day), expires: now.addingTimeInterval(10 * day))
        pinned.pin = "4821"
        pinned.pinSet = 1_700_000_000_000
        let open = MeetingLink(token: "tok-OTHER-456", callID: "c2", title: "Weekly sync", options: ShareOptions(transcript: false, days: nil),
                               created: now.addingTimeInterval(-day))
        var stopped = MeetingLink(token: "tok-STOP-789", callID: "c3", title: "Stopped one", options: ShareOptions(), created: now)
        stopped.stopping = true
        try saveShares([pinned, open, stopped])
        let result = try XCTUnwrap(tools(bookmarked).exportShares())
        XCTAssertEqual(result.name, "Shares 2026-12-17")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Meeting", "Meeting date", "Created", "Expires", "Expiry", "Has a PIN", "Shows"])
        XCTAssertEqual(t.rows.count, 2, "a link that is stopping is not on the page")
        XCTAssertEqual(t.rows[0][0], .text("Weekly sync"))
        XCTAssertEqual(t.rows[0][3], .empty, "never expires is an empty date")
        XCTAssertEqual(t.rows[0][4], .text("Never expires"))
        XCTAssertEqual(t.rows[0][5], .text("No"))
        XCTAssertEqual(t.rows[0][6], .text("Summary"))
        XCTAssertEqual(t.rows[1][1], .dateTime(bookmarked[0].start))
        XCTAssertEqual(t.rows[1][4], .text("Expires in 10 days"))
        XCTAssertEqual(t.rows[1][5], .text("Yes"))
        let csv = String(decoding: result.data(), as: UTF8.self)
        for secret in ["tok-SECRET", "tok-OTHER", "4821", pinned.id, open.id, "http", "1700000000000"] {
            XCTAssertFalse(csv.contains(secret), secret)
        }
    }

    func testSharesCSVJoinsTheServersRowsWithTheirViewsAndNoSecret() throws {
        var pinned = MeetingLink(token: "tok-SECRET-123", callID: "c1", title: "Budget review", options: ShareOptions(),
                                 created: now.addingTimeInterval(-2 * day), expires: now.addingTimeInterval(10 * day))
        pinned.pin = "4821"
        let quiet = MeetingLink(token: "tok-QUIET-000", callID: "c2", title: "Weekly sync", options: ShareOptions(), created: now.addingTimeInterval(-day))
        try saveShares([pinned, quiet])
        let changed = now.addingTimeInterval(3 * day)
        let remote = [
            ServerShare(id: pinned.id, title: "Budget review", created: pinned.created, expires: changed, views: 12, questions: 0, viewers: 5,
                        firstView: nil, lastView: nil, pin: true, pinLocked: false, wrongPins: 0, gone: false),
            ServerShare(id: "other-mac-share", title: "Made on the other Mac", created: now.addingTimeInterval(-3600), expires: nil, views: 0,
                        questions: 0, viewers: nil, firstView: nil, lastView: nil, pin: false, pinLocked: nil, wrongPins: nil, gone: nil),
        ]
        let result = try XCTUnwrap(tools(bookmarked).export(ExportRequest(kind: .shares, remoteShares: remote)))
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Meeting", "Meeting date", "Created", "Expires", "Expiry", "Has a PIN", "Shows", "Views"])
        let budget = try XCTUnwrap(t.rows.first { $0[0] == .text("Budget review") })
        XCTAssertEqual(budget[3], .dateTime(changed), "the server's expiry")
        XCTAssertEqual(budget[4], .text("Expires in 3 days"))
        XCTAssertEqual(budget[7], .number(12, decimals: 0))
        let other = try XCTUnwrap(t.rows.first { $0[0] == .text("Made on the other Mac") }, "a share made on another Mac")
        XCTAssertEqual(other[7], .number(0, decimals: 0))
        let weekly = try XCTUnwrap(t.rows.first { $0[0] == .text("Weekly sync") })
        XCTAssertEqual(weekly[7], .empty, "the server does not list it: its views are not known")
        let csv = String(decoding: result.data(), as: UTF8.self)
        for secret in ["tok-SECRET", "tok-QUIET", "4821", pinned.id, quiet.id, "other-mac-share", "http"] {
            XCTAssertFalse(csv.contains(secret), secret)
        }
        let alone = try table(tools(bookmarked).export(ExportRequest(kind: .shares)))
        XCTAssertFalse(alone.columns.contains { $0.title == "Views" }, "with no rows from the server, no views column")
    }

    func testSharesOfAMeetingThatIsGoneAreLeftOut() throws {
        let kept = MeetingLink(token: "tok-1", callID: "c2", title: "Weekly sync", options: ShareOptions(), created: now)
        let left = MeetingLink(token: "tok-2", callID: "c1", title: "Budget review", options: ShareOptions(), created: now)
        let deleted = MeetingLink(token: "tok-3", callID: "c9", title: "Deleted one", options: ShareOptions(), created: now)
        try saveShares([kept, left, deleted])
        let t = try table(tools(bookmarked, leaving: ["c1"]).exportShares())
        XCTAssertEqual(t.rows.map { $0[0] }, [.text("Weekly sync")])
    }

    func testNoSharesGiveNothing() throws {
        XCTAssertNil(tools().exportShares())
        try saveShares([])
        XCTAssertNil(tools().exportShares())
    }

    // MARK: The app's name

    func testNoExportNamesTheApp() throws {
        try saveTasks(richTasks)
        var link = MeetingLink(token: "tok-1", callID: "c1", title: "Budget review", options: ShareOptions(), created: now)
        link.pin = "4821"
        try saveShares([link])
        let t = tools(bookmarked)
        let results = [t.exportTasks(table: false), t.exportTasks(table: true), t.exportBookmarks(table: false), t.exportBookmarks(table: true), t.exportShares()]
        for result in results {
            let r = try XCTUnwrap(result)
            XCTAssertFalse(r.name.localizedCaseInsensitiveContains("mossad"), r.name)
            switch r.content {
            case .document(let d): XCTAssertFalse(d.allText.contains { $0.localizedCaseInsensitiveContains("mossad") }, r.name)
            case .table(let table): XCTAssertFalse(String(decoding: CSVWriter.data(table), as: UTF8.self).localizedCaseInsensitiveContains("mossad"), r.name)
            }
            XCTAssertFalse(String(decoding: r.data(), as: UTF8.self).localizedCaseInsensitiveContains("mossad"), "\(r.name): the file's bytes and metadata")
        }
    }
}
