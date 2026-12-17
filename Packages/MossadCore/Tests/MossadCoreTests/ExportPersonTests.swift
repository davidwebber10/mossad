import XCTest
@testable import MossadCore

/// The person page as a file: the profile PDF in the spec's nine groups, the Meetings tab and the People list as
/// CSV. Each fact comes from the page's own rule, and what the app does not show is never in the file.
final class ExportPersonTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var paths: Paths!

    private func person(_ id: String, _ name: String, email: String? = nil, owner: Bool = false, off: Bool = false) -> Person {
        var p = Person(id: PersonID(rawValue: id), displayName: name, isOwner: owner, origin: owner ? .owner : .migration, at: now)
        if let email { p.emails = [EmailIdentity(address: email, state: .verified, source: .owner, at: now)] }
        p.doNotProfile = off
        return p
    }

    private var sam: Person {
        var p = person("id-sam", "Sam Carter", email: "sam@example.com")
        p.emails.append(EmailIdentity(address: "old@example.com", state: .rejected, source: .owner, at: now))
        p.directory = DirectoryDetails(jobTitle: "Staff Engineer", department: "Platform", photoURL: nil, source: .googleDirectory, updated: now)
        p.company = "Northwind"
        return p
    }

    private var people: [Person] {
        [person("id-owner", "Avery Webb", owner: true), sam, person("id-ana", "Ana Ruiz", email: "ana@example.com"),
         person("id-dana", "Dana Lee", off: true), person("id-lou", "Lou Park")]
    }

    override func setUpWithError() throws {
        paths = Paths(root: tempDirectory())
        try paths.ensureDirectories()
    }

    /// `count` meetings with Sam, one every 3 days back from now: every third one a group with Ana, the rest 1:1s.
    private func records(_ count: Int = 36) -> [CallRecord] {
        var out: [CallRecord] = []
        for i in 0..<count {
            let start = now.addingTimeInterval(-Double(i * 3 + 1) * 86_400)
            var r = CallRecord(id: "c\(i)", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
            let group = i % 3 == 2
            r.calendarTitle = group ? "Platform review" : "Sam / Avery"
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
            r.speakerPeople = ["me:A": "id-owner", "them:A": "id-sam"]
            r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 60, text: "Shall we look at the budget?"),
                            Utterance(track: .them, speakerLabel: "A", start: 62, end: 400, text: "Yes, the budget is tight this quarter.")]
            if group {
                r.speakerNames["them:B"] = "Ana Ruiz"
                r.speakerPeople?["them:B"] = "id-ana"
                r.utterances.append(Utterance(track: .them, speakerLabel: "B", start: 400, end: 500, text: "The plan holds."))
            }
            r.tags = i % 2 == 0 ? ["Budget"] : ["Hiring"]
            if i == 0 { r.actionItems = [ActionItem(owner: "Sam Carter", task: "Send the vendor list", ownerID: "id-sam")] }
            if i == 1 { r.actionItems = [ActionItem(owner: "Avery Webb", task: "Review the offer letter", ownerID: "id-owner")] }
            out.append(r)
        }
        // A meeting where Sam was only on the invite.
        var invited = CallRecord(id: "inv", platform: .zoom, bundleID: "b", start: now.addingTimeInterval(-40 * 86_400),
                                 end: now.addingTimeInterval(-40 * 86_400 + 1200), status: .written)
        invited.calendarTitle = "All hands"
        invited.speakerNames = ["me:A": "Avery Webb", "them:A": "Lou Park"]
        invited.speakerPeople = ["me:A": "id-owner", "them:A": "id-lou"]
        invited.attendees = ["Sam Carter", "Lou Park"]
        invited.utterances = [Utterance(track: .them, speakerLabel: "A", start: 0, end: 100, text: "Welcome.")]
        out.append(invited)
        return out
    }

    private func tools(records list: [CallRecord]? = nil, personas: Bool = true, people list2: [Person]? = nil, leaving: Set<String>? = nil) -> ChatTools {
        ChatTools(records: list ?? records(), owner: "Avery Webb", paths: paths, people: list2 ?? people, personaTraits: personas,
                  settings: ToolSettings(), now: now, leaving: leaving)
    }

    private func saveRichData() throws {
        var book = NextTimeBook()
        _ = book.add("Ask about the hiring plan", personID: "id-sam", personName: "Sam Carter", at: now)
        _ = book.add("Thank Sam for the vendor review", personID: "id-sam", personName: "Sam Carter", at: now)
        try book.save(to: paths.nextTime)

        var commitments = CommitmentBook()
        var open = Commitment(text: "Share the forecast", to: "Sam Carter", callID: "c0", callTitle: "Sam / Avery", madeAt: now.addingTimeInterval(-86_400), due: nil)
        open.toID = "id-sam"
        var done = Commitment(text: "Send the slides", to: "Sam Carter", callID: "c3", callTitle: "Sam / Avery", madeAt: now.addingTimeInterval(-10 * 86_400), due: nil)
        done.toID = "id-sam"
        done.done = now.addingTimeInterval(-9 * 86_400)
        commitments.items = [open, done]
        try commitments.save(to: paths.commitments)

        var coach = CoachProfile()
        var note = CoachPerson(note: "Sam Carter NOTE", calls: 3, lastSeen: now)
        note.person = "id-sam"
        note.brief = PersonBrief(headline: "Sam Carter BRIEF", sections: [], calls: 3, updated: now)
        coach.people["Sam Carter"] = note
        coach.updateFacts(add: [CoachFact(kind: .relationship, text: "Sam leads the platform budget", person: "id-sam"),
                                CoachFact(kind: .relationship, text: "Dana FACT", person: "id-dana")], remove: [])
        try coach.save(to: paths.coach)
        try savePersonas()
    }

    /// A read with a card of two lines: one to open with, one for the ask.
    private func savePersonas() throws {
        func read(_ id: String, _ name: String) throws -> PersonaSummary {
            var p = Persona(person: id, updated: now)
            p.evidence = [1, 4, 7, 10, 13, 16].map { PersonaTraitsTests.moment($0) }
                + [2, 5, 8, 11, 14, 17].map { PersonaTraitsTests.moment($0, "decision", "in_the_room") }
            p.texts["\(id)|order|answer_first|any"] = PersonaText(statement: "\(name) asks for the answer first.", soDoThis: "Open with the answer.",
                                                                  rating: .medium, written: now, calls: 3, counter: 0)
            p.texts["\(id)|decision|in_the_room|any"] = PersonaText(statement: "\(name) decides in the room.", soDoThis: "Ask for the decision before the meeting ends.",
                                                               rating: .medium, written: now, calls: 3, counter: 0)
            return try XCTUnwrap(PersonaSummary.make(p, answers: [], name: name))
        }
        let copy = SyncedPersonas([try read("id-sam", "Sam"), try read("id-dana", "Dana")])
        try JSONEncoder.callRecord.encode(copy).write(to: paths.coach.appendingPathComponent(SyncedPersonas.fileName))
    }

    private func document(_ result: ExportResult?, file: StaticString = #filePath, line: UInt = #line) throws -> ExportDocument {
        guard case .document(let d) = try XCTUnwrap(result, file: file, line: line).content else {
            XCTFail("not a document", file: file, line: line)
            throw XCTSkip()
        }
        return d
    }

    private func table(_ result: ExportResult?, file: StaticString = #filePath, line: UInt = #line) throws -> ExportTable {
        guard case .table(let t) = try XCTUnwrap(result, file: file, line: line).content else {
            XCTFail("not a table", file: file, line: line)
            throw XCTSkip()
        }
        return t
    }

    private func sections(_ d: ExportDocument) -> [String] {
        d.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
    }

    /// The blocks between a section's label and the next section.
    private func group(_ title: String, in d: ExportDocument) -> [ExportBlock] {
        guard let start = d.blocks.firstIndex(of: .section(title)) else { return [] }
        let rest = d.blocks[(start + 1)...]
        let end = rest.firstIndex { if case .section = $0 { true } else { false } } ?? d.blocks.endIndex
        return Array(d.blocks[(start + 1)..<end])
    }

    // MARK: The profile

    func testAFullPersonHasTheNineGroupsInOrder() throws {
        try saveRichData()
        let result = tools().exportPersonProfile("id-sam")
        XCTAssertEqual(result?.name, "Sam Carter - Profile")
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Person profile")
        XCTAssertEqual(d.title, "Sam Carter")
        XCTAssertEqual(d.monogram, "SC")
        XCTAssertEqual(d.subtitle.first, "Staff Engineer · Platform · Northwind")
        XCTAssertTrue(d.subtitle.contains("sam@example.com"), "\(d.subtitle)")
        XCTAssertFalse(d.allText.joined(separator: "\n").contains("old@example.com"), "a rejected address is not theirs")
        XCTAssertEqual(d.footer, "Sam Carter · Exported \(tools().shortDay(now))")
        XCTAssertEqual(sections(d), ["Next time I see Sam", "How to present to Sam", "By the numbers", "Topics", "Often with",
                                     "How you two talk", "Tasks", "What you confirmed", "Meetings"])

        // The band's four figures, by the rule of the person page.
        XCTAssertEqual(d.tiles.map(\.label), ["meetings", "last met", "how often", "time together"])
        XCTAssertEqual(d.tiles[0].value, "37")
        XCTAssertEqual(d.tiles[0].note, "spoke in 36, only invited to 1")
        XCTAssertEqual(d.tiles[1].value, tools().shortDay(now.addingTimeInterval(-86_400)))
        XCTAssertEqual(d.tiles[2].value, "Several a week")
        XCTAssertEqual(d.tiles[2].note, "30 in the last 90 days")
        XCTAssertEqual(d.tiles[3].value, "18 h", "no \"0 min\" after whole hours")
        XCTAssertFalse(d.allText.contains { $0.contains(" 0 min") }, "\(d.allText)")

        XCTAssertEqual(group("Next time I see Sam", in: d),
                       [.list([ExportItem("Ask about the hiring plan"), ExportItem("Thank Sam for the vendor review")], .check)])
        guard case .card(_, let card)? = group("How to present to Sam", in: d).first else { return XCTFail("no card") }
        let cardText = card.flatMap(\.allText)
        XCTAssertEqual(cardText.first, "Open with the answer.")
        XCTAssertTrue(cardText.contains("Frame the ask") && cardText.contains("Ask for the decision before the meeting ends."), "\(cardText)")
        XCTAssertFalse(d.allText.contains("Sam Carter BRIEF"), "the card replaces the older brief")

        let numbers = group("By the numbers", in: d)
        guard case .tiles(let figures)? = numbers.first else { return XCTFail("no figures") }
        XCTAssertEqual(figures.map(\.label), ["Sam talking", "average talk share", "action items", "first heard"])
        XCTAssertTrue(numbers.contains(.subsection("Together")), "\(numbers)")
        guard let barsAt = numbers.firstIndex(where: { if case .bars = $0 { true } else { false } }),
              case .bars(let shares) = numbers[barsAt] else { return XCTFail("no bars: \(numbers)") }
        XCTAssertEqual(numbers[barsAt - 1], .text("Your talk share", .secondary), "whose share it is, above the bars")
        XCTAssertEqual(shares.map(\.label), ["One to one", "In groups"])
        XCTAssertTrue(shares.allSatisfy { $0.value.hasSuffix("%") && !$0.value.contains(" ") }, "only the percent: \(shares)")
        XCTAssertTrue(numbers.contains { if case .facts(let f) = $0 { f.contains(ExportFact("Open tasks for Sam", "1")) } else { false } }, "\(numbers)")

        XCTAssertEqual(group("Topics", in: d), [.tags(["Budget", "Hiring"])])
        guard case .bars(let often)? = group("Often with", in: d).first else { return XCTFail("no often with") }
        XCTAssertEqual(often.first?.label, "Avery Webb")
        XCTAssertTrue(often.contains { $0.label == "Ana Ruiz" && $0.value == "12 meetings" }, "\(often)")

        let talk = group("How you two talk", in: d)
        guard case .table(let pairs)? = talk.first(where: { if case .table = $0 { true } else { false } }) else { return XCTFail("no table") }
        XCTAssertEqual(pairs.columns.map(\.title), ["", "You", "Sam"])
        XCTAssertEqual(pairs.rows.first, [.text("Speaks first"), .text("36"), .text("0")])
        XCTAssertTrue(talk.contains(.text("36 calls together, 18 h, about every 3 days", .body)), "\(talk)")
        XCTAssertFalse(talk.contains(.subsection("How often")), "the chart's own title is the one heading")
        XCTAssertTrue(talk.contains { if case .charts(let c) = $0 { c.map(\.title) == ["Calls a week"] } else { false } })

        let tasks = group("Tasks", in: d).flatMap(\.allText)
        for words in ["You promised Sam", "Share the forecast", "Send the slides", "Sam owes you", "Send the vendor list",
                      "Yours from your 1:1s", "Review the offer letter"] {
            XCTAssertTrue(tasks.contains(words), "\(words): \(tasks)")
        }
        XCTAssertTrue(group("Tasks", in: d).contains { if case .list(let items, .check) = $0 { items.contains { $0.text == "Send the slides" && $0.done } } else { false } })

        XCTAssertEqual(group("What you confirmed", in: d).first, .list([ExportItem("Sam leads the platform budget")], .bullet), "a fact, not a thing to do")
        let knowledge = group("What you confirmed", in: d).flatMap(\.allText)
        XCTAssertTrue(knowledge.contains("Sam leads the platform budget"), "\(knowledge)")
        XCTAssertTrue(knowledge.contains("How they think") && knowledge.contains("Sam asks for the answer first."), "\(knowledge)")
        XCTAssertFalse(d.allText.contains("Dana FACT"))

        guard case .table(let meetings)? = group("Meetings", in: d).first else { return XCTFail("no meetings") }
        XCTAssertEqual(meetings.columns.map(\.title), ["Date", "Title", "Minutes", "Part"])
        XCTAssertEqual(meetings.rows.count, 37)
        XCTAssertEqual(meetings.rows.first, [.date(now.addingTimeInterval(-86_400)), .text("Sam / Avery"), .number(30, decimals: 0), .text("Spoke")])
        XCTAssertTrue(meetings.rows.contains { $0[1] == .text("All hands") && $0[3] == .text("Invited") })

        let text = d.allText.joined(separator: "\n")
        for never in ["Speaker ", "not known", "Not known", "id-sam", "c0"] { XCTAssertFalse(text.contains(never), never) }
        ExportSamples.write(try XCTUnwrap(result), "person-profile.pdf")
    }

    func testAPersonWithNothingHasTheHeaderOnly() throws {
        let result = tools(records: []).exportPersonProfile("Lou Park")
        let d = try document(result)
        XCTAssertEqual(d.title, "Lou Park")
        XCTAssertEqual(d.monogram, "LP")
        XCTAssertEqual(d.subtitle, [])
        XCTAssertEqual(d.tiles, [])
        XCTAssertEqual(d.blocks, [])
        ExportSamples.write(try XCTUnwrap(result), "person-empty.pdf")
    }

    func testAPersonWhoIsNotSavedButHasAVoiceIsTheListsName() throws {
        let voice = VoiceProfile(name: "Ana Ruiz", isOwner: false, embeddings: [], email: "ana@example.com")
        let tools = ChatTools(records: records(), owner: "Avery Webb", paths: paths, people: [person("id-owner", "Avery Webb", owner: true)],
                              profiles: [voice], settings: ToolSettings(), now: now)
        let d = try document(tools.exportPersonProfile("Ana Ruiz"))
        XCTAssertEqual(d.title, "Ana Ruiz")
        XCTAssertEqual(d.subtitle, ["ana@example.com"])
        XCTAssertEqual(d.tiles.first?.value, "12")
        XCTAssertNil(tools.exportPersonProfile("Nobody Here"))
    }

    func testTheOwnersOwnPageLeavesOutWhatNeedsAnotherPerson() throws {
        try saveRichData()
        let d = try document(tools().exportPersonProfile("id-owner"))
        XCTAssertEqual(d.title, "Avery Webb")
        XCTAssertEqual(sections(d), ["By the numbers", "Often with", "Tasks", "Meetings"])
        XCTAssertEqual(d.tiles.map(\.label), ["meetings", "last meeting", "how often", "in meetings"])
        guard case .tiles(let figures)? = group("By the numbers", in: d).first else { return XCTFail("no figures") }
        XCTAssertEqual(figures.first?.label, "total talk time")
        XCTAssertTrue(group("Tasks", in: d).flatMap(\.allText).contains("Your action items"))
        XCTAssertFalse(d.allText.contains { $0.contains("Sam Carter BRIEF") || $0.contains("answer first") })
    }

    func testNoCardForAPersonWhoKeepsNoReadOrWithTheSwitchOff() throws {
        try saveRichData()
        let records = records().map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "Dana Lee"
            r.speakerPeople?["them:A"] = "id-dana"
            return r
        }
        let dana = try document(tools(records: records).exportPersonProfile("id-dana"))
        XCTAssertFalse(sections(dana).contains("How to present to Dana"), "\(sections(dana))")
        XCTAssertFalse(dana.allText.contains { $0.contains("answer first") || $0.contains("Dana FACT") || $0.contains("BRIEF") }, "\(dana.allText)")

        let off = try document(tools(personas: false).exportPersonProfile("id-sam"))
        XCTAssertFalse(sections(off).contains("How to present to Sam"), "\(sections(off))")
        XCTAssertFalse(off.allText.contains { $0.contains("answer first") || $0.contains("BRIEF") }, "\(off.allText)")
        XCTAssertTrue(sections(off).contains("Next time I see Sam"), "the owner's own points stay")
    }

    func testTheOlderBriefShowsWhenThereIsNoCard() throws {
        try saveRichData()
        try FileManager.default.removeItem(at: paths.coach.appendingPathComponent(SyncedPersonas.fileName))
        let d = try document(tools().exportPersonProfile("id-sam"))
        guard case .card(_, let card)? = group("How to present to Sam", in: d).first else { return XCTFail("no card: \(sections(d))") }
        XCTAssertTrue(card.flatMap(\.allText).contains("Sam Carter BRIEF"))
    }

    func testTwoPeopleOfOneNameGiveTheNoteAndNoCoachNotes() throws {
        try saveRichData()
        let two = people + [person("id-sam2", "Sam Carter", email: "sam2@example.com")]
        let d = try document(tools(people: two).exportPersonProfile("id-sam2"))
        XCTAssertEqual(d.blocks.first, .text("Two saved people have this name, so the numbers by name count both.", .note))
        XCTAssertFalse(sections(d).contains("How to present to Sam"), "\(sections(d))")
        XCTAssertFalse(d.allText.contains { $0.contains("BRIEF") || $0.contains("answer first") }, "\(d.allText)")
        // By the name, as the People list opens the one page of that name.
        let byName = try document(tools(people: two).exportPersonProfile("Sam Carter"))
        XCTAssertEqual(byName.blocks.first, .text("Two saved people have this name, so the numbers by name count both.", .note))
    }

    func testAPromiseOfAMeetingThatIsGoneIsLeftOut() throws {
        try saveRichData()
        let d = try document(tools(leaving: ["c0"]).exportPersonProfile("id-sam"))
        XCTAssertFalse(d.allText.contains("Share the forecast"))
        XCTAssertTrue(d.allText.contains("Send the slides"))
    }

    func testMoreThan200MeetingsGive200RowsAndTheEarlierLine() throws {
        let d = try document(tools(records: records(236)).exportPersonProfile("id-sam"))
        let meetings = group("Meetings", in: d)
        guard case .table(let t)? = meetings.first else { return XCTFail("no table") }
        XCTAssertEqual(t.rows.count, 200)
        XCTAssertEqual(meetings.last, .text("and 37 earlier meetings", .note))
    }

    // MARK: CSV

    func testTheMeetingsCSVHasEveryRow() throws {
        let result = tools(records: records(236)).exportPersonMeetings("id-sam")
        XCTAssertEqual(result?.name, "Sam Carter - Meetings")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Date", "Title", "Minutes", "Platform", "Spoke or invited", "Source", "Tags"])
        XCTAssertEqual(t.rows.count, 237)
        XCTAssertEqual(t.rows.first, [.dateTime(now.addingTimeInterval(-86_400)), .text("Sam / Avery"), .number(30, decimals: 0),
                                      .text("Google Meet"), .text("Spoke"), .text("Recording"), .text("Budget")])
        XCTAssertNil(tools(records: []).exportPersonMeetings("id-sam"), "no meeting, nothing to export")
    }

    func testThePeopleCSVListsThePeoplePageInItsOrder() throws {
        let result = tools().exportPeople()
        XCTAssertEqual(result?.name, "People \(CSVWriter.field(.date(now), timeZone: .current))")
        let t = try table(result)
        XCTAssertEqual(t.columns.map(\.title), ["Name", "Job title", "Department", "Company", "Addresses", "Meetings", "Last met",
                                                "Time together (min)", "Talk time (min)"])
        XCTAssertEqual(t.rows.first?.first, .text("Avery Webb"), "the owner first, as the list")
        let samRow = try XCTUnwrap(t.rows.first { $0.first == .text("Sam Carter") })
        XCTAssertEqual(samRow, [.text("Sam Carter"), .text("Staff Engineer"), .text("Platform"), .text("Northwind"), .text("sam@example.com"),
                                .number(36, decimals: 0), .date(now.addingTimeInterval(-86_400)), .number(36 * 30, decimals: 0),
                                .number(203, decimals: 0)])
        let dana = try XCTUnwrap(t.rows.first { $0.first == .text("Dana Lee") })
        XCTAssertEqual(dana[6], .empty, "never met: an empty cell, never 0")
        XCTAssertEqual(dana[8], .empty)
    }

    func testThePeopleCSVCountsAsTheListRowDoes() throws {
        // Sam spoke in 3 meetings and was only invited to 10 more, newer ones: the list row says 3, and its last day.
        var list = Array(records(3))
        for i in 0..<10 {
            let start = now.addingTimeInterval(-Double(i) * 3600)
            var r = CallRecord(id: "inv\(i)", platform: .zoom, bundleID: "b", start: start, end: start.addingTimeInterval(600), status: .written)
            r.speakerNames = ["me:A": "Avery Webb", "them:A": "Lou Park"]
            r.attendees = ["Sam Carter", "Lou Park"]
            r.utterances = [Utterance(track: .them, speakerLabel: "A", start: 0, end: 100, text: "Welcome.")]
            list.append(r)
        }
        let t = try table(tools(records: list).exportPeople())
        let samRow = try XCTUnwrap(t.rows.first { $0.first == .text("Sam Carter") })
        let stats = try XCTUnwrap(PersonStatistics.compute(list)["Sam Carter"])
        XCTAssertEqual(samRow[5], .number(3, decimals: 0))
        XCTAssertEqual(samRow[6], .date(try XCTUnwrap(stats.lastHeard)))
    }

    func testThePeopleCSVOf300PeopleAnd500MeetingsIsQuick() throws {
        let names = (0..<300).map { "Person \($0) Carter" }
        let saved = [person("id-owner", "Avery Webb", owner: true)] + names.enumerated().map { person("id-\($0.offset)", $0.element, email: "p\($0.offset)@example.com") }
        let list = (0..<500).map { i -> CallRecord in
            let start = now.addingTimeInterval(-Double(i) * 86_400)
            var r = CallRecord(id: "m\(i)", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(1800), status: .written)
            r.speakerNames = ["me:A": "Avery Webb", "them:A": names[i % 300], "them:B": names[(i * 7) % 300]]
            r.attendees = (0..<12).map { names[(i + $0 * 13) % 300] }
            r.utterances = [Utterance(track: .them, speakerLabel: "A", start: 0, end: 100, text: "Hello."),
                            Utterance(track: .them, speakerLabel: "B", start: 100, end: 200, text: "Hi.")]
            return r
        }
        let tools = tools(records: list, people: saved)
        let began = Date()
        let t = try table(tools.exportPeople())
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
        XCTAssertEqual(t.rows.count, 301)
    }
}
