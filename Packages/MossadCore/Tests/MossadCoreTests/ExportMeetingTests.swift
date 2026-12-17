import XCTest
@testable import MossadCore

/// The meeting exports: the meeting PDF with and without its transcript, its Analytics tab, the transcript and the
/// action items as CSV, the Meetings list, and the page "Before this meeting". Never anything of the coach.
final class ExportMeetingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var paths: Paths!

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    private var people: [Person] {
        let owner = Person(id: PersonID(rawValue: "id-owner"), displayName: "Avery Webb", isOwner: true, origin: .owner, at: now)
        var sam = Person(id: PersonID(rawValue: "id-sam"), displayName: "Sam Carter", origin: .migration, at: now)
        sam.emails = [EmailIdentity(address: "sam@example.com", state: .verified, source: .owner, at: now)]
        let ana = Person(id: PersonID(rawValue: "id-ana"), displayName: "Ana Ruiz", origin: .migration, at: now)
        return [owner, sam, ana]
    }

    private func record(_ id: String = "c1", days: Double = 1, title: String = "Budget review", notes: Bool = false) -> CallRecord {
        let start = now.addingTimeInterval(-days * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.calendarTitle = title
        r.attendees = ["sam@example.com", "Ana Ruiz"]
        r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 400, text: "Let me look at it and get back to you."),
                        Utterance(track: .them, speakerLabel: "A", start: 400, end: 1200, text: "When can we see the forecast?"),
                        Utterance(track: .them, speakerLabel: "B", start: 1200, end: 1300, text: "I can help with that.")]
        r.headline = "The budget holds until the forecast lands."
        r.summary = "The team went over the **budget**.\n\n- Spend is on plan\n- The forecast is late"
        r.topics = [SummaryTopic(title: "Forecast", summary: "Sam sends it by **Friday**."), SummaryTopic(title: "Hiring", summary: "- Two roles stay open")]
        r.decisions = [Decision(text: "Hold the budget", at: 300), Decision(text: "Review again in March")]
        r.actionItems = [ActionItem(owner: "Sam Carter", task: "Send the forecast"), ActionItem(owner: "Avery Webb", task: "Send the deck to finance"),
                         ActionItem(owner: "Avery Webb", task: "Book the review room")]
        r.markers = [TranscriptMarker(offset: 410, text: "Bookmark", isBookmark: true, note: "Forecast date")]
        r.kind = "Monthly update"
        r.tags = ["Budget"]
        if notes { r.source = CallRecord.geminiNotesSource }
        return r
    }

    private func tools(_ records: [CallRecord]? = nil, settings: ToolSettings = ToolSettings()) -> ChatTools {
        ChatTools(records: records ?? [record()], owner: "Avery Webb", paths: paths, people: people, settings: settings, now: now)
    }

    private struct Missing: Error {}

    private func document(_ result: ExportResult?) throws -> ExportDocument {
        guard case .document(let d)? = result?.content else { XCTFail("no document"); throw Missing() }
        return d
    }

    private func table(_ result: ExportResult?) throws -> ExportTable {
        guard case .table(let t)? = result?.content else { XCTFail("no table"); throw Missing() }
        return t
    }

    private func sections(_ d: ExportDocument) -> [String] {
        d.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
    }

    /// The blocks after a section's label, up to the next section.
    private func blocks(_ d: ExportDocument, in section: String) -> [ExportBlock] {
        guard let i = d.blocks.firstIndex(of: .section(section)) else { return [] }
        return Array(d.blocks[(i + 1)...].prefix { if case .section = $0 { false } else if case .pageBreak = $0 { false } else { true } })
    }

    private func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private func csv(_ t: ExportTable) -> String { String(decoding: CSVWriter.data(t), as: UTF8.self) }

    // MARK: The meeting

    func testTheMeetingPDFHasTheHeaderTheTilesAndTheGroupsInOrder() throws {
        let result = tools().exportMeeting("c1", transcript: false)
        let d = try document(result)
        XCTAssertEqual(result?.name, "\(day(record().start)) Budget review")
        XCTAssertEqual(tools().exportMeeting("c1", transcript: true)?.name, "\(day(record().start)) Budget review - With transcript")
        XCTAssertEqual(d.eyebrow, "Meeting")
        XCTAssertEqual(d.title, "Budget review")
        XCTAssertTrue(d.subtitle.first?.hasPrefix("Zoom · ") == true, "\(d.subtitle)")
        XCTAssertTrue(d.subtitle.contains { $0.contains("Monthly update") && $0.contains("Budget") }, "\(d.subtitle)")
        XCTAssertEqual(d.tiles.map(\.label), ["Length", "People", "Action items", "Decisions"])
        XCTAssertEqual(d.tiles.map(\.value), ["30 min", "3", "3", "2"])
        XCTAssertEqual(sections(d), ["Summary", "Topics", "Action items", "Decisions", "Bookmarks", "Invited"])
        XCTAssertEqual(blocks(d, in: "Summary").first, .text("The budget holds until the forecast lands.", .lead))
        XCTAssertTrue(blocks(d, in: "Summary").contains(.text("The team went over the budget.", .body)), "markdown is read, not shown")
        XCTAssertTrue(blocks(d, in: "Summary").contains(.list([ExportItem("Spend is on plan"), ExportItem("The forecast is late")], .bullet)))
        XCTAssertEqual(blocks(d, in: "Topics").first, .subsection("Forecast"))
        XCTAssertTrue(blocks(d, in: "Topics").contains(.text("Sam sends it by Friday.", .body)))
        XCTAssertEqual(blocks(d, in: "Decisions"), [.list([ExportItem("Hold the budget", trailing: "5:00"), ExportItem("Review again in March")], .bullet)])
        XCTAssertTrue(d.allText.contains("Forecast date"))
        XCTAssertTrue(d.allText.contains("Sam Carter: When can we see the forecast?"), "\(d.allText)")
        guard case .list(let invited, _)? = blocks(d, in: "Invited").first else { return XCTFail("invited") }
        XCTAssertEqual(invited.map(\.text), ["Sam Carter", "Ana Ruiz"])
        XCTAssertEqual(invited.first?.detail, "sam@example.com")
        XCTAssertFalse(d.blocks.contains(.pageBreak))
        XCTAssertFalse(d.blocks.contains { if case .transcript = $0 { true } else { false } })
        XCTAssertFalse(d.allText.contains { $0.contains("Mossad") }, "no app name")
        XCTAssertTrue(d.footer.hasPrefix("Budget review · Exported"))
    }

    func testTheTranscriptComesOnANewPageWithTheOwnersLinesMarked() throws {
        let d = try document(tools().exportMeeting("c1", transcript: true))
        let i = try XCTUnwrap(d.blocks.firstIndex(of: .pageBreak))
        XCTAssertEqual(d.blocks[i + 1], .section("Transcript"))
        guard case .transcript(let lines) = d.blocks[i + 2] else { return XCTFail("the lines") }
        XCTAssertEqual(lines.map(\.speaker), ["Avery Webb", "Sam Carter", "Speaker A"])
        XCTAssertEqual(lines.map(\.isOwner), [true, false, false])
        XCTAssertEqual(lines[1].time, "6:40")
        XCTAssertEqual(lines[1].text, "When can we see the forecast?")
    }

    func testNoMeetingPDFHoldsAnythingOfTheCoach() throws {
        var review = CoachReview(headline: "COACH HEADLINE", overview: "COACH OVERVIEW", strengths: [], improvements: [], focusProgress: nil)
        review.value = MeetingValue(rating: .low, reason: "COACH REASON", action: .shorten, suggestion: "COACH SUGGESTION")
        review.tryNext = CoachNote(text: "COACH LINE", quote: "Let me look at it and get back to you.", at: 0, say: "COACH SAY", skill: CoachSkill.commitmentDates.rawValue)
        try FileManager.default.createDirectory(at: paths.callDirectory("c1"), withIntermediateDirectories: true)
        try review.save(in: paths.callDirectory("c1"))
        var on = ToolSettings()
        on.coach = true
        let t = tools(settings: on)
        for result in [t.exportMeeting("c1", transcript: false), t.exportMeeting("c1", transcript: true), t.exportMeetingAnalytics("c1")] {
            let text = try document(result).allText.joined(separator: "\n")
            XCTAssertFalse(text.contains("COACH"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("coach"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("rated"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("rating"), text)
        }
    }

    func testANotesOnlyMeetingSaysSoAndHasGeminisNotes() throws {
        var r = record(notes: true)
        r.utterances = []
        r.gemini = GeminiNotesRef(docID: "doc", title: "Notes", url: URL(string: "https://docs.google.com/document/d/doc"), eventID: nil, imported: now,
                                  notes: "Sam will send the forecast.")
        let d = try document(tools([r]).exportMeeting("c1", transcript: true))
        XCTAssertTrue(d.subtitle.contains { $0.contains("From Gemini notes") }, "\(d.subtitle)")
        XCTAssertTrue(sections(d).contains("Notes by Gemini"))
        XCTAssertTrue(blocks(d, in: "Notes by Gemini").contains(.text("Sam will send the forecast.", .body)))
        XCTAssertFalse(sections(d).contains("Talk share"), "a share by time is not known from notes")
        XCTAssertFalse(sections(d).contains("Transcript"), "no line, no transcript group")
        XCTAssertFalse(d.allText.contains { $0.contains("docs.google.com") }, "no link")

        // With Gemini's transcript, the Analytics tab is by words.
        let words = try document(tools([record(notes: true)]).exportMeetingAnalytics("c1"))
        XCTAssertTrue(sections(words).contains("Words"), "\(sections(words))")
        XCTAssertFalse(sections(words).contains("Talk time"))
        XCTAssertTrue(words.subtitle.contains { $0.contains("From Gemini notes") })
        XCTAssertTrue(words.tiles.contains { $0.label == "Your share of the words" }, "\(words.tiles)")
    }

    func testAMeetingThatIsNotWrittenOrIsGoneGivesNothing() {
        var failed = record("c9")
        failed.status = .failed
        let t = tools([record(), failed])
        XCTAssertNil(t.exportMeeting("c9", transcript: false))
        XCTAssertNil(t.exportMeeting("c9", transcript: true))
        XCTAssertNil(t.exportMeetingAnalytics("c9"))
        XCTAssertNil(t.exportTranscript("c9"))
        XCTAssertNil(t.exportActionItems("c9"))
        XCTAssertNil(t.exportMeeting("gone", transcript: false))
        XCTAssertNil(t.exportActionItems("gone"))
    }

    // MARK: Action items

    func testAnActionItemHasAStateOnlyWhereTheOwnersOwnTaskGivesOne() throws {
        var book = CommitmentBook()
        var done = Commitment(text: "Send the deck to finance", to: "Sam Carter", callID: "c1", callTitle: "Budget review", madeAt: now, due: nil, created: now)
        done.done = now
        let open = Commitment(text: "Book the review room", to: nil, callID: "c1", callTitle: "Budget review", madeAt: now, due: nil, created: now)
        book.items = [done, open]
        try book.save(to: paths.commitments)

        let d = try document(tools().exportMeeting("c1", transcript: false))
        guard case .list(let items, let marker)? = blocks(d, in: "Action items").first else { return XCTFail("a checklist") }
        XCTAssertEqual(marker, .check)
        XCTAssertEqual(items.map(\.text), ["Send the forecast", "Send the deck to finance", "Book the review room"], "the meeting's order")
        XCTAssertEqual(items.map(\.done), [false, true, false])
        XCTAssertEqual(items.map(\.trailing), [nil, "Done", "Open"], "another person's item has no state")
        XCTAssertEqual(items.map(\.detail), ["Sam Carter", "Avery Webb", "Avery Webb"])

        let result = tools().exportActionItems("c1")
        XCTAssertEqual(result?.name, "\(day(record().start)) Budget review - Action items")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Owner", "Item", "State"])
        XCTAssertEqual(t.rows[0], [.text("Sam Carter"), .text("Send the forecast"), .empty])
        XCTAssertEqual(t.rows[1], [.text("Avery Webb"), .text("Send the deck to finance"), .text("Done")])
        XCTAssertEqual(t.rows[2][2], .text("Open"))
    }

    func testWithoutTheTasksNoItemHasAState() throws {
        let d = try document(tools().exportMeeting("c1", transcript: false))
        guard case .list(let items, _)? = blocks(d, in: "Action items").first else { return XCTFail("a checklist") }
        XCTAssertTrue(items.allSatisfy { !$0.done && $0.trailing == nil }, "\(items)")
        var none = record()
        none.actionItems = []
        XCTAssertNil(tools([none]).exportActionItems("c1"), "nothing to list")
        XCTAssertFalse(sections(try document(tools([none]).exportMeeting("c1", transcript: false))).contains("Action items"), "never an empty group")
    }

    // MARK: Transcript CSV

    func testTheTranscriptCSVHasTheTimeTheSecondsTheSpeakerAndGuardsAFormula() throws {
        var r = record()
        r.utterances.append(Utterance(track: .them, speakerLabel: "A", start: 1305.6, end: 1320, text: "=SUM(A1:A3) is the total"))
        let result = tools([r]).exportTranscript("c1")
        XCTAssertEqual(result?.name, "\(day(r.start)) Budget review - Transcript")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Time", "Seconds", "Speaker", "Text"])
        XCTAssertEqual(t.rows.count, 4)
        XCTAssertEqual(t.rows[1], [.text("00:06:40"), .number(400, decimals: 0), .text("Sam Carter"), .text("When can we see the forecast?")])
        XCTAssertEqual(t.rows[3][1], .number(1305, decimals: 0))
        XCTAssertTrue(csv(t).contains(",'=SUM(A1:A3) is the total"), csv(t))
    }

    // MARK: The list

    func testTheListKeepsItsOrderAndLeavesOutAMeetingThatIsGone() throws {
        var older = record("c2", days: 3, title: "=Hiring sync")
        older.actionItems = []
        older.summary = nil
        older.decisions = []
        let t = tools([record(), older])
        let result = t.exportMeetingList(["c2", "gone", "c1"])
        XCTAssertEqual(result?.name, "Meetings \(day(now))")
        let listed = try table(result)
        XCTAssertEqual(listed.columns.map(\.title), ["Date", "Start", "End", "Minutes", "Title", "Platform", "Kind", "Tags", "People",
                                                     "Action items", "Decisions", "Source"])
        XCTAssertEqual(listed.rows.map { $0[4] }, [.text("=Hiring sync"), .text("Budget review")])
        XCTAssertEqual(listed.rows[1][0], .date(record().start))
        XCTAssertEqual(listed.rows[1][3], .number(30, decimals: 0))
        XCTAssertEqual(listed.rows[1][9], .number(3, decimals: 0))
        XCTAssertEqual(listed.rows[0][9], .empty, "no summary: not known, never 0")
        XCTAssertEqual(listed.rows[1][8], .text("Ana Ruiz; Avery Webb; Sam Carter"))
        XCTAssertEqual(listed.rows[1][11], .text("Recording"))
        XCTAssertTrue(csv(listed).contains(",'=Hiring sync,"), "a title is never a formula")

        let all = try table(t.exportMeetingList(nil))
        XCTAssertEqual(all.rows.map { $0[4] }, [.text("Budget review"), .text("=Hiring sync")], "newest first")
        XCTAssertNil(t.exportMeetingList(["gone"]))
    }

    // MARK: Before this meeting

    private func weekly() -> [CallRecord] {
        (1...3).map { n in
            let start = now.addingTimeInterval(-Double(n) * 7 * 86_400)
            var r = CallRecord(id: "w\(n)", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
            r.calendarTitle = "Weekly sync"
            r.calendarSeriesID = "g-weekly"
            r.attendees = ["Sam Carter"]
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
            r.speakerPeople = ["me:A": "id-owner", "them:A": "id-sam"]
            r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 600, text: "Let us go through the roadmap."),
                            Utterance(track: .them, speakerLabel: "A", start: 600, end: 1500, text: "The roadmap slips a week.")]
            r.summary = "The roadmap."
            r.decisions = [Decision(text: "Ship the beta in March")]
            r.actionItems = [ActionItem(owner: "Sam Carter", task: "Draft the launch plan", ownerID: "id-sam")]
            r.headline = "Roadmap review \(n)"
            return r
        }
    }

    private func saveCalendar() throws {
        var e = CalendarEventInfo(title: "Weekly sync", start: now.addingTimeInterval(86_400), end: now.addingTimeInterval(86_400 + 1800),
                                  attendees: ["Sam Carter", "Avery Webb"], text: "https://meet.google.com/abc-defg-hij", isAllDay: false)
        e.seriesID = "g-weekly"
        e.isRecurring = true
        try CalendarSnapshot([e], saved: now.addingTimeInterval(-600)).save(to: paths.calendar)
    }

    func testThePrepPageComesFromTheSavedCalendar() throws {
        let t = ChatTools(records: weekly(), owner: "Avery Webb", paths: paths, people: people, settings: ToolSettings(), now: now)
        let id = "upcoming:\(Int(now.addingTimeInterval(86_400).timeIntervalSince1970)):Weekly sync"
        XCTAssertNil(t.exportPrep(id), "no calendar read yet")
        try saveCalendar()
        var book = NextTimeBook()
        let series = try XCTUnwrap(t.catalog(now: now).all.first)
        _ = book.add("Ask about the beta date", series: series, at: now)
        try book.save(to: paths.nextTime)

        let result = t.exportPrep(id)
        XCTAssertEqual(result?.name, "\(day(now.addingTimeInterval(86_400))) Weekly sync - Before this meeting")
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Before this meeting")
        XCTAssertEqual(d.title, "Weekly sync")
        XCTAssertEqual(Array(sections(d).prefix(2)), ["Your points", "Before this meeting"])
        XCTAssertTrue(sections(d).contains("Invited") && sections(d).contains("Last time") && sections(d).contains("The series"), "\(sections(d))")
        XCTAssertTrue(sections(d).contains("Action items from last time"))
        XCTAssertEqual(blocks(d, in: "Your points"), [.list([ExportItem("Ask about the beta date")], .check)])
        XCTAssertTrue(d.allText.contains("Ship the beta in March"))
        XCTAssertTrue(d.allText.contains("Draft the launch plan"))
        XCTAssertTrue(d.allText.contains("Sam Carter"))
        XCTAssertFalse(d.allText.contains { $0.contains("Mossad") || $0.contains("meet.google.com") }, "\(d.allText)")
        XCTAssertNil(t.exportPrep("upcoming:0:Nothing"))
    }

    // MARK: Analytics

    func testTheAnalyticsPDFIsTheTabWithoutWhatTheCallCannotGive() throws {
        let result = tools().exportMeetingAnalytics("c1")
        XCTAssertEqual(result?.name, "\(day(record().start)) Budget review - Analytics")
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Meeting analytics")
        XCTAssertEqual(sections(d).first, "What stood out")
        XCTAssertTrue(sections(d).contains("Talk time") && sections(d).contains("Conversation flow") && sections(d).contains("Delivery"), "\(sections(d))")
        XCTAssertFalse(sections(d).contains("Cost"))
        XCTAssertTrue(d.tiles.contains { $0.label == "Your talk share" })
        let bars: [ExportBar] = blocks(d, in: "Talk time").compactMap { if case .bars(let b) = $0 { b } else { nil } }.first ?? []
        XCTAssertEqual(Set(bars.map(\.label)), ["Sam Carter", "Avery Webb", "Speaker A"])
        // The owner answered nobody: the reply time is not known, so its cell is empty, never 0.
        let flow = blocks(d, in: "Conversation flow").compactMap { if case .table(let t) = $0 { t } else { nil } }.first
        let answers = try XCTUnwrap(flow?.columns.firstIndex { $0.title == "Answers after" })
        let ownerRow = try XCTUnwrap(flow?.rows.first { $0.first == .text("Avery Webb") })
        XCTAssertEqual(ownerRow[answers], .empty)
    }

    // MARK: Samples

    func testTheMeetingPDFHoldsNoTalkTimeByPerson() throws {
        for transcript in [false, true] {
            let d = try document(tools().exportMeeting("c1", transcript: transcript))
            XCTAssertFalse(d.blocks.contains { if case .bars = $0 { true } else { false } }, "talk time is analytics, not for the people of the meeting")
            XCTAssertFalse(sections(d).contains("Talk share"))
        }
    }

    func testTheTrendChartsNeedFiveEarlierMeetingsAndSayThisCallInTheCaption() throws {
        func charts(earlier: Int) throws -> [ExportChart] {
            let t = ChatTools(records: [richRecord()] + planning(earlier), owner: "Avery Webb", paths: paths, people: people, settings: ToolSettings(), now: now)
            return try document(t.exportMeetingAnalytics("rich")).blocks.flatMap { block -> [ExportChart] in if case .charts(let c) = block { c } else { [] } }
        }
        XCTAssertTrue(try charts(earlier: 4).isEmpty, "a row of dots says little")
        let shown = try charts(earlier: 7)
        XCTAssertEqual(shown.map(\.title), ["Your talk share", "Length"])
        for chart in shown {
            let caption = try XCTUnwrap(chart.caption)
            XCTAssertTrue(caption.hasPrefix("This call ") && caption.contains(", usually "), caption)
        }
    }

    func testNoExportNamesTheApp() throws {
        let s = try samples()
        for result in [s.meeting, s.full, s.analytics, s.prep] {
            XCTAssertFalse(try document(result).allText.contains { $0.localizedCaseInsensitiveContains("Mossad") }, result.name)
        }
        for result in [s.tools.exportTranscript("rich"), s.tools.exportActionItems("rich"), s.tools.exportMeetingList(nil)] {
            XCTAssertFalse(csv(try table(result)).localizedCaseInsensitiveContains("Mossad"))
        }
    }

    /// Earlier meetings of the rich record's series, a week apart.
    private func planning(_ n: Int) -> [CallRecord] {
        (0..<n).map { k -> CallRecord in
            var r = record("h\(k)", days: Double(k + 1) * 7, title: "Quarterly planning")
            r.utterances = (0..<40).map { i in Utterance(track: i % 3 == 0 ? .me : .them, speakerLabel: "A", start: Double(i) * 40, end: Double(i) * 40 + 35,
                                                           text: "Line \(i) of an earlier planning meeting, with a question?") }
            return r
        }
    }

    private func samples() throws -> (tools: ChatTools, meeting: ExportResult, full: ExportResult, analytics: ExportResult, prep: ExportResult) {
        let rich = richRecord()
        var book = CommitmentBook()
        var done = Commitment(text: "Send the revised plan to Ana", to: "Ana Ruiz", callID: rich.id, callTitle: rich.title, madeAt: rich.start, due: nil, created: now)
        done.done = now
        book.items = [done, Commitment(text: "Book a room for the offsite", to: nil, callID: rich.id, callTitle: rich.title, madeAt: rich.start, due: nil, created: now)]
        try book.save(to: paths.commitments)
        let t = ChatTools(records: [rich] + planning(7) + weekly(), owner: "Avery Webb", paths: paths, people: people, settings: ToolSettings(), now: now)
        let meeting = try XCTUnwrap(t.exportMeeting(rich.id, transcript: false))
        let full = try XCTUnwrap(t.exportMeeting(rich.id, transcript: true))
        let lines = try document(full).blocks.compactMap { if case .transcript(let l) = $0 { l.count } else { nil } }.first ?? 0
        XCTAssertGreaterThanOrEqual(lines, 150)
        let analytics = try XCTUnwrap(t.exportMeetingAnalytics(rich.id))

        try saveCalendar()
        var points = NextTimeBook()
        let series = try XCTUnwrap(t.catalog(now: now).all.first { $0.title == "Weekly sync" })
        _ = points.add("Ask about the beta date", series: series, at: now)
        _ = points.add("Agree who owns the launch email", series: series, at: now)
        try points.save(to: paths.nextTime)
        let prep = try XCTUnwrap(t.exportPrep("upcoming:\(Int(now.addingTimeInterval(86_400).timeIntervalSince1970)):Weekly sync"))
        return (t, meeting, full, analytics, prep)
    }

    func testSamples() throws {
        let s = try samples()
        ExportSamples.write(s.meeting, "meeting.pdf")
        ExportSamples.write(s.full, "meeting-with-transcript.pdf")
        ExportSamples.write(s.analytics, "meeting-analytics.pdf")
        ExportSamples.write(s.prep, "prep.pdf")
    }

    /// A long planning meeting with four voices, a summary with topics, decisions, items, and bookmarks.
    private func richRecord() -> CallRecord {
        let start = now.addingTimeInterval(-2 * 86_400)
        var r = CallRecord(id: "rich", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(55 * 60), status: .written)
        r.calendarTitle = "Quarterly planning"
        r.attendees = ["sam@example.com", "Ana Ruiz", "dana.lee@example.com"]
        r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter", "them:B": "Ana Ruiz"]
        let said = ["We should agree on the launch date before the end of the week.",
                    "The beta has three open bugs, and two of them block the release.",
                    "Can we move the review to Thursday so finance can join?",
                    "I think the budget holds if we keep the contractor through March.",
                    "Let me check with the design team and come back to you tomorrow.",
                    "That works for me. I will write it up in the planning doc."]
        let keys: [(Track, String)] = [(.me, "A"), (.them, "A"), (.them, "B"), (.them, "C")]
        r.utterances = (0..<180).map { i in
            let (track, label) = keys[(i * 7 + i / 5) % keys.count]
            let at = Double(i) * 18
            return Utterance(track: track, speakerLabel: label, start: at, end: at + 15, text: said[i % said.count])
        }
        r.headline = "The launch moves to April; the budget holds with the contractor through March."
        r.summary = "The team went over the **beta**, the budget, and the launch.\n\nThe beta still has blocking bugs, so the launch moves.\n\n- Two bugs block the release\n- Finance joins the next review"
        r.topics = [SummaryTopic(title: "The beta", summary: "Three bugs are open. Two block the release; Sam owns both."),
                    SummaryTopic(title: "Budget", summary: "- The contractor stays through **March**\n- No new spend this quarter"),
                    SummaryTopic(title: "Launch", summary: "The date moves to **April 14**, pending the bug fixes.")]
        r.decisions = [Decision(text: "Move the launch to April 14", at: 1260), Decision(text: "Keep the contractor through March", at: 2100),
                       Decision(text: "Hold the review on Thursdays")]
        r.actionItems = [ActionItem(owner: "Sam Carter", task: "Fix the two blocking bugs"), ActionItem(owner: "Avery Webb", task: "Send the revised plan to Ana"),
                         ActionItem(owner: "Ana Ruiz", task: "Invite finance to the review"), ActionItem(owner: "Avery Webb", task: "Book a room for the offsite")]
        r.markers = [TranscriptMarker(offset: 1262, text: "Bookmark", isBookmark: true, note: "The new launch date"),
                     TranscriptMarker(offset: 2400, text: "Bookmark", isBookmark: true, note: nil)]
        r.kind = "Planning"
        r.tags = ["Launch", "Budget"]
        return r
    }
}
