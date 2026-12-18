import XCTest
@testable import MossadCore

/// The person page as a file: the profile PDF with its first page and its groups, the Meetings tab and the People
/// list as CSV. Each fact comes from the page's own rule, and what the app does not show is never in the file.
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
        p.directory = DirectoryDetails(jobTitle: "VP Finance", department: "Finance", photoURL: nil, source: .googleDirectory, updated: now)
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

    private func hero(_ d: ExportDocument, file: StaticString = #filePath, line: UInt = #line) throws -> ExportHero {
        guard case .hero(let h)? = d.blocks.first else {
            XCTFail("no hero first: \(d.blocks.first.map { "\($0)" } ?? "nothing")", file: file, line: line)
            throw XCTSkip()
        }
        return h
    }

    private let shared = ExportBlock.text("Two saved people have this name, so the numbers by name count both.", .note)

    func testAFullPersonHasTheGroupsInOrder() throws {
        try saveRichData()
        let result = tools().exportPersonProfile("id-sam")
        XCTAssertEqual(result?.name, "Sam Carter - Profile")
        let d = try document(result)
        XCTAssertEqual(d.eyebrow, "Person profile")
        XCTAssertEqual(d.title, "Sam Carter")
        XCTAssertEqual(d.footer, "Sam Carter · Exported \(tools().shortDay(now))")
        // The hero is the page's head: the document's own header holds nothing a second time.
        XCTAssertEqual(d.subtitle, [])
        XCTAssertNil(d.monogram)
        XCTAssertEqual(d.tiles, [])
        let h = try hero(d)
        XCTAssertEqual(h.name, "Sam Carter")
        XCTAssertEqual(h.monogram, "SC")
        XCTAssertEqual(h.subtitle, "VP Finance · Finance · Northwind")
        XCTAssertEqual(h.detail, "sam@example.com")
        XCTAssertFalse(d.allText.joined(separator: "\n").contains("old@example.com"), "a rejected address is not theirs")
        XCTAssertNil(h.archetype, "no archetype was given")
        XCTAssertEqual(h.powers, [])
        XCTAssertEqual(sections(d), ["How to present to Sam", "By the numbers", "Topics", "Often with", "What you confirmed", "How you two talk",
                                     "Next time I see Sam", "Tasks", "Meetings"])

        // The band's four figures, by the rule of the person page.
        XCTAssertEqual(h.figures.map(\.label), ["meetings", "last met", "how often", "time together"])
        XCTAssertEqual(h.figures[0].value, "37")
        XCTAssertEqual(h.figures[0].note, "spoke in 36, only invited to 1")
        XCTAssertEqual(h.figures[1].value, tools().shortDay(now.addingTimeInterval(-86_400)))
        XCTAssertEqual(h.figures[2].value, "Several a week")
        XCTAssertEqual(h.figures[2].note, "30 in the last 90 days")
        XCTAssertEqual(h.figures[3].value, "18 h", "no \"0 min\" after whole hours")
        XCTAssertFalse(d.allText.contains { $0.contains(" 0 min") }, "\(d.allText)")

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

        XCTAssertEqual(group("What you confirmed", in: d).first, .list([ExportItem("Sam leads the platform budget")], .bullet), "a fact, not a thing to do")
        let knowledge = group("What you confirmed", in: d).flatMap(\.allText)
        XCTAssertTrue(knowledge.contains("How they think") && knowledge.contains("Sam asks for the answer first."), "\(knowledge)")
        XCTAssertFalse(d.allText.contains("Dana FACT"))

        let talk = group("How you two talk", in: d)
        guard case .table(let pairs)? = talk.first(where: { if case .table = $0 { true } else { false } }) else { return XCTFail("no table") }
        XCTAssertEqual(pairs.columns.map(\.title), ["", "You", "Sam"])
        XCTAssertEqual(pairs.rows.first, [.text("Speaks first"), .text("36"), .text("0")])
        XCTAssertTrue(talk.contains(.text("36 calls together, 18 h, about every 3 days", .body)), "\(talk)")
        XCTAssertFalse(talk.contains(.subsection("How often")), "the chart's own title is the one heading")
        XCTAssertTrue(talk.contains { if case .charts(let c) = $0 { c.map(\.title) == ["Calls a week"] } else { false } })

        XCTAssertEqual(group("Next time I see Sam", in: d),
                       [.list([ExportItem("Ask about the hiring plan"), ExportItem("Thank Sam for the vendor review")], .check)])
        XCTAssertEqual(group("Tasks", in: d), [.subsection("Yours from your 1:1s"),
                                               .list([ExportItem("Review the offer letter", detail: "Sam / Avery · \(tools().shortDay(now.addingTimeInterval(-4 * 86_400)))")], .bullet)])

        guard case .table(let meetings)? = group("Meetings", in: d).first else { return XCTFail("no meetings") }
        XCTAssertEqual(meetings.columns.map(\.title), ["Date", "Title", "Minutes", "Part"])
        XCTAssertEqual(meetings.rows.count, 37)
        XCTAssertEqual(meetings.rows.first, [.date(now.addingTimeInterval(-86_400)), .text("Sam / Avery"), .number(30, decimals: 0), .text("Spoke")])
        XCTAssertTrue(meetings.rows.contains { $0[1] == .text("All hands") && $0[3] == .text("Invited") })

        let text = d.allText.joined(separator: "\n")
        for never in ["Speaker ", "not known", "Not known", "id-sam", "c0"] { XCTAssertFalse(text.contains(never), never) }
    }

    func testThePDFHoldsNoPromiseAndNothingThePersonOwes() throws {
        try saveRichData()
        let d = try document(tools().exportPersonProfile("id-sam", extras: Self.fullExtras))
        for gone in ["You promised Sam", "Sam owes you", "Share the forecast", "Send the slides", "Send the vendor list"] {
            XCTAssertFalse(d.allText.contains { $0.contains(gone) }, gone)
        }
        // The two groups that stay, each on its own page.
        let tasks = group("Tasks", in: d).flatMap(\.allText)
        XCTAssertEqual(tasks.first, "Yours from your 1:1s")
        XCTAssertTrue(tasks.contains("Review the offer letter"), "\(tasks)")
        let owner = try document(tools().exportPersonProfile("id-owner"))
        let own = group("Tasks", in: owner).flatMap(\.allText)
        XCTAssertEqual(own.first, "Your action items")
        XCTAssertTrue(own.contains("Review the offer letter"), "\(own)")
        // The Tasks page's exports still have the promises.
        guard case .table(let t)? = tools().export(ExportRequest(kind: .tasksTable))?.content else { return XCTFail("not a table") }
        XCTAssertTrue(t.rows.contains { $0.contains(.text("Share the forecast")) }, "\(t.rows)")
    }

    func testAPersonWithNothingHasTheNameOnly() throws {
        let result = tools(records: []).exportPersonProfile("Lou Park")
        let d = try document(result)
        XCTAssertEqual(d.title, "Lou Park")
        XCTAssertEqual(d.blocks, [.hero(ExportHero(name: "Lou Park", monogram: "LP"))])
        XCTAssertEqual(d.allText, ["Person profile", "LP", "Lou Park", d.footer])
        ExportSamples.write(try XCTUnwrap(result), "person-empty.pdf")
    }

    func testAPersonWhoIsNotSavedButHasAVoiceIsTheListsName() throws {
        let voice = VoiceProfile(name: "Ana Ruiz", isOwner: false, embeddings: [], email: "ana@example.com")
        let tools = ChatTools(records: records(), owner: "Avery Webb", paths: paths, people: [person("id-owner", "Avery Webb", owner: true)],
                              profiles: [voice], settings: ToolSettings(), now: now)
        let d = try document(tools.exportPersonProfile("Ana Ruiz"))
        XCTAssertEqual(d.title, "Ana Ruiz")
        XCTAssertNil(try hero(d).subtitle)
        XCTAssertEqual(try hero(d).detail, "ana@example.com")
        XCTAssertEqual(try hero(d).figures.first?.value, "12")
        XCTAssertNil(tools.exportPersonProfile("Nobody Here"))
    }

    func testTheOwnersOwnPageLeavesOutWhatNeedsAnotherPerson() throws {
        try saveRichData()
        let d = try document(tools().exportPersonProfile("id-owner"))
        XCTAssertEqual(d.title, "Avery Webb")
        XCTAssertEqual(sections(d), ["By the numbers", "Often with", "Tasks", "Meetings"])
        XCTAssertEqual(try hero(d).figures.map(\.label), ["meetings", "last meeting", "how often", "in meetings"])
        guard case .tiles(let figures)? = group("By the numbers", in: d).first else { return XCTFail("no figures") }
        XCTAssertEqual(figures.first?.label, "total talk time")
        XCTAssertTrue(group("Tasks", in: d).flatMap(\.allText).contains("Your action items"))
        XCTAssertFalse(d.allText.contains { $0.contains("Sam Carter BRIEF") || $0.contains("answer first") })
    }

    func testNoCardForAPersonWhoKeepsNoReadOrWithTheSwitchOff() throws {
        try saveRichData()
        let dana = try document(tools(records: danaRecords()).exportPersonProfile("id-dana"))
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
        XCTAssertEqual(d.blocks[1], shared, "right under the name")
        XCTAssertFalse(sections(d).contains("How to present to Sam"), "\(sections(d))")
        XCTAssertFalse(d.allText.contains { $0.contains("BRIEF") || $0.contains("answer first") }, "\(d.allText)")
        // By the name, as the People list opens the one page of that name.
        let byName = try document(tools(people: two).exportPersonProfile("Sam Carter"))
        XCTAssertEqual(byName.blocks[1], shared)
    }

    func testWhatAMeetingThatIsGoneGaveIsLeftOut() throws {
        try saveRichData()
        func open(_ d: ExportDocument) -> String? {
            for case .facts(let facts) in group("By the numbers", in: d) { return facts.first { $0.label == "Open tasks for Sam" }?.value }
            return nil
        }
        XCTAssertEqual(open(try document(tools().exportPersonProfile("id-sam"))), "1")
        XCTAssertEqual(open(try document(tools(leaving: ["c0"]).exportPersonProfile("id-sam"))), "0", "the promise of a meeting that left is not counted")
        let d = try document(tools(leaving: ["c1"]).exportPersonProfile("id-sam"))
        XCTAssertFalse(d.allText.contains("Review the offer letter"))
        XCTAssertFalse(sections(d).contains("Tasks"), "a group with nothing to show is left out")
    }

    func testMoreThan200MeetingsGive200RowsAndTheEarlierLine() throws {
        let d = try document(tools(records: records(236)).exportPersonProfile("id-sam"))
        let meetings = group("Meetings", in: d)
        guard case .table(let t)? = meetings.first else { return XCTFail("no table") }
        XCTAssertEqual(t.rows.count, 200)
        XCTAssertEqual(meetings.last, .text("and 37 earlier meetings", .note))
    }

    // MARK: The person page's new parts

    private func danaRecords() -> [CallRecord] {
        records().map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "Dana Lee"
            r.speakerPeople?["them:A"] = "id-dana"
            return r
        }
    }

    /// Everything the person page can add, for a made-up person.
    static let fullExtras = PersonExportExtras(
        archetype: "The Auditor",
        line: "Sam checks the numbers before the story. Sam looks at what can go wrong first, and seldom decides in the room.",
        superpower: "Finds the weak number in a plan before it costs money.",
        kryptonite: "A number that you cannot source. Sam stops listening there.",
        weeks: ExportWeeks(counts: [1, 1, 2, 1, 0, 1, 1, 2, 1, 1, 1, 2, 1, 1, 0, 1, 1, 3, 1, 1, 2, 1, 1, 2, 1, 2],
                           labels: [("Jul", 0), ("Aug", 2), ("Sep", 7), ("Oct", 11), ("Nov", 15), ("Dec", 20), ("Jan", 24)]
                               .map { ExportWeeks.Label(index: $0.1, text: $0.0) },
                           state: "In rhythm · 6 weeks in a row", stateTone: .good,
                           facts: [ExportFact("your usual rhythm", "Each week"), ExportFact("longest gap, in September", "3 weeks"),
                                   ExportFact("first met", "Mar 2025")]),
        read: ExportRead(
            headline: "Sam trusts a claim only after seeing what it was measured against, and decides once the downside has a number.",
            sections: [
                ExportRead.Section("How Sam thinks", points: [
                    ExportRead.Point("Sam tests a new idea by asking what it compares with. Until there is a baseline, Sam treats the idea as a guess and holds back a view.",
                                     proofs: ["Dec 3 · “what does that compare with?”", "Nov 12 · “against which quarter?”", "Oct 8 · “so what was it before?”"]),
                    ExportRead.Point("Sam looks for what can go wrong before what can go right. A plan with no named risk reads to Sam as a plan that nobody has checked.",
                                     proofs: ["Dec 10 · “and if that slips a month?”", "Nov 19 · “what breaks first?”"]),
                    ExportRead.Point("Sam changes position when shown a number that was not there before, and almost never because the same point comes again with more force.",
                                     proofs: ["Nov 5 · “okay, that I did not have. Then yes.”", "Sep 24 · “you said that already”"]),
                ]),
                ExportRead.Section("How Sam engages", points: [
                    ExportRead.Point("A short “yep” from Sam means that Sam is listening, not that Sam agrees. Sam agrees by saying the plan back in other words.",
                                     proofs: ["Dec 10 · “yep. yep. go on.”", "Nov 26 · “so we hold the date and cut the scope, right?”"]),
                    ExportRead.Point("When Sam goes quiet after a number, Sam is checking it. The next question shows what did not add up.",
                                     proofs: ["Nov 12 · “hang on, is that net?”", "Oct 22 · “that is before the refund, I think”"]),
                ]),
                ExportRead.Section("How to engage Sam", points: [
                    ExportRead.Point("Give the answer and its baseline in one sentence, then stop. Sam asks for the path when Sam wants it.",
                                     say: "We are 4 points over plan, against 2 last quarter. Do you want the detail?",
                                     proofs: ["Dec 3 · “good, that is all I needed”"]),
                    ExportRead.Point("Name the main risk before Sam does. It shows that the plan was checked, and Sam moves to the decision sooner.",
                                     say: "The one thing that can break this is the vendor date.",
                                     proofs: ["Nov 19 · “thanks for saying that first”"]),
                ]),
                ExportRead.Section("What Sam expects", points: [
                    ExportRead.Point("Every number comes with its source and its date. Sam holds a quick update to this standard as much as a board paper.",
                                     proofs: ["Dec 10 · “as of when?”", "Oct 8 · “who pulled this?”", "Sep 24 · “is that the closed month?”"]),
                ]),
                ExportRead.Section("Watch out for", points: [
                    ExportRead.Point("“Let me think about it” is not a soft no. Sam comes back with a decision, most often in two days, and expects the open points to be closed by then.",
                                     proofs: ["Nov 26 · “I thought about it. Let us do it.”", "Oct 22 · “I will come back to you on Thursday”"]),
                ]),
            ]),
        dials: [ExportDial(left: "Answer first", right: "Path first", value: 0.14, owner: 0.74, leans: .left),
                ExportDial(left: "Big picture", right: "Detail", value: 0.82, owner: 0.3, leans: .right),
                ExportDial(left: "Decides in the room", right: "Takes time", value: 0.78, owner: 0.22, leans: .right),
                ExportDial(left: "Upside first", right: "Downside first", value: 0.88, owner: 0.38, leans: .right),
                ExportDial(left: "Says no plainly", right: "Says no later", value: 0.26, owner: 0.44, leans: .left),
                ExportDial(left: "Short turns", right: "Long turns", value: nil)],
        pairs: [ExportPair(differs: true, text: "You open with the path. Sam wants the answer first.",
                           tip: "Say the answer in your first sentence, then the reasons."),
                ExportPair(differs: true, text: "You decide in the room. Sam asks for time.",
                           tip: "Send the numbers the day before, so the time is already used."),
                ExportPair(differs: false, text: "You both say no plainly.", tip: "A direct objection is safe here.")],
        talk: ExportSplit(left: 0.32, right: 0.59, leftLabel: "You 32%", rightLabel: "Sam 59%", caption: "Of the talk in your 1:1s"),
        tiles: [ExportTile("4 · 11", "cut-ins an hour", note: "you · Sam"), ExportTile("6 · 14", "questions a call", note: "you · Sam")],
        smallTalk: [ExportItem("Goes to Italy in January, two weeks in Puglia", trailing: "Dec 3"),
                    ExportItem("Daughter plays in the cup final on Saturday", trailing: "Dec 10"),
                    ExportItem("Moved to a new house in October", trailing: "Nov 5")],
        phrases: [ExportPhrase("net-net", count: 41, weight: 1), ExportPhrase("what's the ask", count: 23, weight: 2),
                  ExportPhrase("walk me through", count: 19, weight: 2), ExportPhrase("at the end of the day", count: 14, weight: 3),
                  ExportPhrase("show me the delta", count: 11, weight: 3), ExportPhrase("fair enough", count: 9, weight: 3)])

    func testTheExtrasMakeTheFirstPageAndTheNewOrder() throws {
        try saveRichData()
        let e = Self.fullExtras
        let d = try document(tools().exportPersonProfile("id-sam", extras: e))
        let h = try hero(d)
        XCTAssertEqual(h.label, "How Sam works")
        XCTAssertEqual(h.archetype, "The Auditor")
        XCTAssertEqual(h.line, e.line)
        XCTAssertEqual(h.powers, [ExportFact("Superpower", "Finds the weak number in a plan before it costs money."),
                                  ExportFact("Kryptonite", "A number that you cannot source. Sam stops listening there.")])
        XCTAssertEqual(h.figures.count, 4)
        XCTAssertEqual(sections(d), ["Pulse", "The coach’s read", "Style", "You and Sam", "Small talk", "Signature phrases", "By the numbers", "Topics",
                                     "Often with", "What you confirmed", "How you two talk", "Next time I see Sam", "Tasks", "Meetings"])
        // The first page is the hero and the Pulse: the read opens the next one.
        XCTAssertEqual(group("Pulse", in: d), [.weeks(try XCTUnwrap(e.weeks)), .pageBreak])
        XCTAssertEqual(group("The coach’s read", in: d), [.read(try XCTUnwrap(e.read))])
        XCTAssertEqual(group("Style", in: d), [.dials(e.dials, name: "Sam")])
        XCTAssertEqual(group("You and Sam", in: d), [.pairs(e.pairs), .split(try XCTUnwrap(e.talk)), .tiles(e.tiles)])
        XCTAssertEqual(group("Small talk", in: d), [.list(e.smallTalk, .bullet), .text("Only what Sam said in a call.", .note)])
        XCTAssertEqual(group("Signature phrases", in: d),
                       [.phrases(e.phrases), .text("The words Sam says much more often than the other people in your meetings.", .note)])
        XCTAssertFalse(sections(d).contains("How to present to Sam"), "the read takes the card's place")
        XCTAssertFalse(d.allText.contains("Open with the answer."))
    }

    func testThePulseTakesThePlaceOfTheCallsAWeekChart() throws {
        try saveRichData()
        func charts(_ d: ExportDocument) -> [String] {
            group("How you two talk", in: d).flatMap { block -> [String] in
                if case .charts(let c) = block { return c.map(\.title) }
                return []
            }
        }
        XCTAssertEqual(charts(try document(tools().exportPersonProfile("id-sam"))), ["Calls a week"])
        // The same weeks twice in one document say nothing new.
        let weeks = PersonExportExtras(weeks: Self.fullExtras.weeks)
        XCTAssertEqual(charts(try document(tools().exportPersonProfile("id-sam", extras: weeks))), [])
        XCTAssertEqual(charts(try document(tools().exportPersonProfile("id-sam", extras: PersonExportExtras(weeks: ExportWeeks(counts: []))))), ["Calls a week"])
    }

    func testALongTitleIsCutInTheTalkTimeBarsAndWholeInTheTable() throws {
        let long = "Quarter close with the platform group, procurement, and the regional finance leads"
        let list = records().map { r -> CallRecord in
            var r = r
            if r.id == "c0" { r.calendarTitle = long }
            return r
        }
        let d = try document(tools(records: list).exportPersonProfile("id-sam"))
        let bars = group("How you two talk", in: d).flatMap { block -> [String] in
            if case .bars(let b) = block { return b.map(\.label) }
            return []
        }
        // The day never breaks over two lines: a year alone on a line reads as a mistake.
        let day = tools().shortDay(now.addingTimeInterval(-86_400)).replacingOccurrences(of: " ", with: "\u{A0}")
        XCTAssertFalse(day.contains(" "))
        XCTAssertEqual(bars.first, "Quarter close with the platform…, \(day)", "cut at a word, with the day that tells two meetings apart")
        XCTAssertTrue(bars.contains { $0.hasPrefix("Sam / Avery, ") }, "a short title is whole")
        guard case .table(let meetings)? = group("Meetings", in: d).first else { return XCTFail("no meetings") }
        XCTAssertEqual(meetings.rows.first?[1], .text(long))
    }

    func testWithNoReadTheCardOfNowShowsInItsPlace() throws {
        try saveRichData()
        var e = Self.fullExtras
        e.read = nil
        let d = try document(tools().exportPersonProfile("id-sam", extras: e))
        XCTAssertEqual(Array(sections(d).prefix(3)), ["Pulse", "How to present to Sam", "Style"])
        XCTAssertFalse(d.blocks.contains(.pageBreak), "the card follows on the first page")
        e.read = ExportRead(headline: " ", sections: [])
        XCTAssertEqual(Array(sections(try document(tools().exportPersonProfile("id-sam", extras: e))).prefix(3)), ["Pulse", "How to present to Sam", "Style"],
                       "a read with nothing in it is no read")
    }

    func testAPartWithNothingToShowIsLeftOut() throws {
        var e = PersonExportExtras(dials: [ExportDial(left: "Short turns", right: "Long turns", value: nil, owner: 0.4)])
        e.weeks = ExportWeeks(counts: [])
        let bare = try document(tools().exportPersonProfile("id-sam", extras: e))
        for part in ["Pulse", "The coach’s read", "Style", "You and Sam", "Small talk", "Signature phrases"] {
            XCTAssertFalse(sections(bare).contains(part), "\(part): a dial needs the person's place, and week bars need a week")
        }
        // "You and Sam" shows with any one of its three parts.
        e.talk = Self.fullExtras.talk
        XCTAssertEqual(group("You and Sam", in: try document(tools().exportPersonProfile("id-sam", extras: e))), [.split(try XCTUnwrap(e.talk))])
        e.talk = ExportSplit(left: 0, right: 0, leftLabel: "You", rightLabel: "Sam")
        e.tiles = Self.fullExtras.tiles
        XCTAssertEqual(group("You and Sam", in: try document(tools().exportPersonProfile("id-sam", extras: e))), [.tiles(e.tiles)])
        // A line and two sentences with no archetype mean nothing alone.
        let h = try hero(try document(tools().exportPersonProfile("id-sam", extras: PersonExportExtras(line: "A line", superpower: "A", kryptonite: "B"))))
        XCTAssertEqual(h.allText.filter { ["A line", "A", "B", "Superpower", "Kryptonite", "How Sam works"].contains($0) }, [])
    }

    /// The strings that only the extras hold, the Pulse left out.
    private var extraWords: [String] {
        var e = Self.fullExtras
        e.weeks = nil
        let blocks: [ExportBlock] = [.read(e.read ?? ExportRead()), .dials(e.dials, name: ""), .pairs(e.pairs), .tiles(e.tiles), .phrases(e.phrases)]
        // The days of the small talk are left out: a meeting of the table can have the same day.
        return [e.archetype, e.line, e.superpower, e.kryptonite].compactMap { $0 } + blocks.flatMap(\.allText) + e.smallTalk.map(\.text)
            + (e.talk?.allText ?? []) + ["Superpower", "Kryptonite", "The coach’s read", "Style", "Small talk", "Signature phrases"]
    }

    private func assertOnlyThePulse(_ d: ExportDocument, _ first: String, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(sections(d).contains("Pulse"), "the Pulse is a count of meetings", file: file, line: line)
        XCTAssertEqual(group("Pulse", in: d), [.weeks(try XCTUnwrap(Self.fullExtras.weeks))], file: file, line: line)
        XCTAssertFalse(sections(d).contains("You and \(first)"), file: file, line: line)
        let text = d.allText
        for words in extraWords where !["You", "Sam"].contains(words) {
            XCTAssertFalse(text.contains { $0.contains(words) }, "it holds: \(words)", file: file, line: line)
        }
        XCTAssertEqual(try hero(d).powers, [], file: file, line: line)
        XCTAssertNil(try hero(d).archetype, file: file, line: line)
    }

    func testAPersonWhoKeepsNoReadGetsOnlyThePulse() throws {
        try saveRichData()
        let d = try document(tools(records: danaRecords()).exportPersonProfile("id-dana", extras: Self.fullExtras))
        try assertOnlyThePulse(d, "Dana")
        XCTAssertEqual(sections(d).first, "Pulse")
    }

    func testTheOwnersOwnPageAndTwoPeopleOfOneNameGetOnlyThePulse() throws {
        try saveRichData()
        try assertOnlyThePulse(try document(tools().exportPersonProfile("id-owner", extras: Self.fullExtras)), "Avery")
        // With two people of one name the page's person is not sure, so what was read about one of them stays out.
        let two = people + [person("id-sam2", "Sam Carter", email: "sam2@example.com")]
        let d = try document(tools(people: two).exportPersonProfile("Sam Carter", extras: Self.fullExtras))
        try assertOnlyThePulse(d, "Sam")
        XCTAssertEqual(d.blocks[1], shared)
    }

    func testWithTheReadsOffTheCoachsPartsAreLeftOutAndTheCountsStay() throws {
        try saveRichData()
        let d = try document(tools(personas: false).exportPersonProfile("id-sam", extras: Self.fullExtras))
        XCTAssertNil(try hero(d).archetype, "the archetype is the coach's read")
        XCTAssertEqual(try hero(d).powers, [])
        XCTAssertEqual(Array(sections(d).prefix(5)), ["Pulse", "You and Sam", "Small talk", "Signature phrases", "By the numbers"])
        let e = Self.fullExtras
        XCTAssertEqual(group("You and Sam", in: d), [.split(try XCTUnwrap(e.talk)), .tiles(e.tiles)], "the numbers, without the sentences from the habits")
        let text = d.allText
        for words in ExportBlock.read(try XCTUnwrap(e.read)).allText + ExportBlock.pairs(e.pairs).allText + ["Answer first", "No dot: not known yet"] {
            XCTAssertFalse(text.contains(words), words)
        }
    }

    // MARK: The samples

    /// The weeks of the sample, oldest first: two of them have no meeting.
    private static let sampleWeeks = [1, 1, 2, 1, 0, 1, 1, 2, 1, 1, 1, 2, 1, 1, 0, 1, 1, 3, 1, 1, 2, 1, 1, 2, 1, 2]

    /// Meetings that agree with the sample's weeks, under the titles a real calendar has, one of them long enough to
    /// wrap in the table. The newest is "c0", as in the fixture.
    private func sampleRecords() -> [CallRecord] {
        let oneToOne = ["Sam / Avery", "Budget check-in", "Forecast walk-through", "Vendor contract"]
        let groups = ["Finance review", "Quarter close with the platform group, procurement, and the regional finance leads", "Hiring plan"]
        let minutes = [30, 45, 25, 60, 30, 50, 40]
        let tags = [["Budget", "Forecast"], ["Hiring"], ["Vendors", "Budget"], ["Quarter close"], ["Board paper", "Forecast"]]
        var out: [CallRecord] = []
        var i = 0
        for (back, count) in Self.sampleWeeks.reversed().enumerated() {
            for slot in 0..<count {
                let start = now.addingTimeInterval(-Double(back * 7 + 1 + slot * 2) * 86_400)
                let length = Double(minutes[i % minutes.count] * 60)
                var r = CallRecord(id: "c\(i)", platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(length), status: .written)
                let group = i % 4 == 3
                r.calendarTitle = group ? groups[(i / 4) % groups.count] : oneToOne[(i - i / 4) % oneToOne.count]
                r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
                r.speakerPeople = ["me:A": "id-owner", "them:A": "id-sam"]
                let mine = length * [0.30, 0.34, 0.29, 0.33][i % 4], theirs = length * (group ? 0.38 : [0.60, 0.57, 0.62, 0.58][i % 4])
                r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: mine, text: "Shall we look at the budget?"),
                                Utterance(track: .them, speakerLabel: "A", start: mine + 2, end: mine + 2 + theirs, text: "Yes, the budget is tight this quarter.")]
                if group {
                    r.speakerNames["them:B"] = "Ana Ruiz"
                    r.speakerPeople?["them:B"] = "id-ana"
                    r.utterances.append(Utterance(track: .them, speakerLabel: "B", start: mine + theirs + 4, end: mine + theirs + 4 + length * 0.2, text: "The plan holds."))
                }
                r.tags = tags[i % tags.count]
                if i == 0 { r.actionItems = [ActionItem(owner: "Sam Carter", task: "Send the vendor list", ownerID: "id-sam")] }
                if i == 1 { r.actionItems = [ActionItem(owner: "Avery Webb", task: "Review the offer letter", ownerID: "id-owner")] }
                out.append(r)
                i += 1
            }
        }
        return out + records().filter { $0.id == "inv" }
    }

    /// A Pulse for a sample: a month's name under the first week of each month, and the month of the first meeting.
    private func samplePulse(_ counts: [Int], state: String? = nil, facts: [ExportFact] = []) -> ExportWeeks {
        let month = Date.FormatStyle().month(.abbreviated)
        func day(_ week: Int, _ back: Int) -> Date { now.addingTimeInterval(-Double((counts.count - 1 - week) * 7 + back) * 86_400) }
        var labels: [ExportWeeks.Label] = []
        var before = ""
        for week in counts.indices {
            let name = day(week, 6).formatted(month)
            if name != before { labels.append(ExportWeeks.Label(index: week, text: name)) }
            before = name
        }
        let first = day(counts.firstIndex { $0 > 0 } ?? 0, 1).formatted(.dateTime.month(.abbreviated).year())
        return ExportWeeks(counts: counts, labels: labels, state: state, stateTone: .good, facts: facts + [ExportFact("first met", first)])
    }

    func testTheSampleOfAFullPerson() throws {
        try saveRichData()
        var extras = Self.fullExtras
        extras.weeks = samplePulse(Self.sampleWeeks, state: "In rhythm · 11 weeks in a row",
                                   facts: [ExportFact("your usual rhythm", "Each week"), ExportFact("longest gap, twice", "2 weeks")])
        let result = try XCTUnwrap(tools(records: sampleRecords()).exportPersonProfile("id-sam", extras: extras))
        let d = try document(result)
        XCTAssertEqual(sections(d).count, 14, "every part is filled")
        XCTAssertEqual(try hero(d).figures.first?.value, "33")
        XCTAssertEqual(try hero(d).figures.first?.note, "spoke in 32, only invited to 1")
        let layout = PDFComposer.layout(d, page: .letter)
        XCTAssertGreaterThanOrEqual(layout.pages.count, 4)
        // The first page is the hero and the Pulse; the read opens the second.
        let first = layout.pages[0].content.compactMap(\.text)
        for words in ["Sam Carter", "The Auditor", "SUPERPOWER", "KRYPTONITE", "PULSE", "In rhythm · 11 weeks in a row", "first met"] {
            XCTAssertTrue(first.contains(words), "not on page 1: \(words)")
        }
        XCTAssertFalse(first.contains("THE COACH’S READ"))
        XCTAssertEqual(layout.pages[1].content.first?.text, "THE COACH’S READ")
        // The Meetings table runs over a page end, and its header stands on each of its pages.
        let withRows = layout.pages.filter { $0.content.contains { $0.role == .tableCell && $0.text == "Spoke" } }
        XCTAssertGreaterThan(withRows.count, 1)
        for page in withRows { XCTAssertTrue(page.content.contains { $0.role == .tableHeader && $0.text == "PART" }) }
        for page in layout.pages.dropLast() { XCTAssertNotEqual(page.content.last?.role, .sectionLabel, "a label alone at a page's foot") }
        // A4 is narrower and taller: the first page holds the same parts.
        let a4 = PDFComposer.layout(d, page: .a4)
        XCTAssertTrue(a4.pages[0].content.contains { $0.text == "first met" })
        XCTAssertEqual(a4.pages[1].content.first?.text, "THE COACH’S READ")
        ExportSamples.write(result, "person-profile.pdf")
        if let folder = ProcessInfo.processInfo.environment["MOSSAD_EXPORT_SAMPLES"], !folder.isEmpty {
            try PDFComposer.data(d, page: .a4).write(to: URL(fileURLWithPath: folder).appendingPathComponent("person-profile-a4.pdf"))
        }
    }

    func testTheSampleOfAThinPerson() throws {
        let lee = person("id-lee", "Lee Park", email: "lee@example.com")
        let three = records(3).filter { $0.id != "inv" }.map { r -> CallRecord in
            var r = r
            r.calendarTitle = "Lee / Avery"
            if let week = Int(r.id.dropFirst()) {
                r.start = now.addingTimeInterval(-Double(week * 7 + 1) * 86_400)
                r.end = r.start.addingTimeInterval(1800)
            }
            r.speakerNames["them:A"] = "Lee Park"
            r.speakerPeople?["them:A"] = "id-lee"
            r.actionItems = []
            return r
        }
        var counts = Array(repeating: 0, count: 26)
        for week in [23, 24, 25] { counts[week] = 1 }
        let extras = PersonExportExtras(weeks: samplePulse(counts))
        let result = try XCTUnwrap(tools(records: three, people: people + [lee]).exportPersonProfile("id-lee", extras: extras))
        let d = try document(result)
        XCTAssertNil(try hero(d).archetype)
        XCTAssertEqual(try hero(d).figures.first?.value, "3")
        XCTAssertEqual(sections(d), ["Pulse", "By the numbers", "Topics", "Often with", "How you two talk", "Meetings"])
        XCTAssertFalse(d.blocks.contains(.pageBreak))
        XCTAssertLessThanOrEqual(PDFComposer.layout(d, page: .letter).pages.count, 2)
        ExportSamples.write(result, "person-thin.pdf")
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
        XCTAssertEqual(samRow, [.text("Sam Carter"), .text("VP Finance"), .text("Finance"), .text("Northwind"), .text("sam@example.com"),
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
