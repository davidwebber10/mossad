import XCTest
@testable import MossadCore

/// The profile PDF takes the person page's own data: the same records and files give the page, and the file is
/// that page as blocks. Nothing is passed in by hand, and the samples are made the same way.
final class ExportPersonPageTests: XCTestCase {
    private var world: PersonPageWorld!
    private let calendar = PersonPageWorld.calendar

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func document(_ result: ExportResult?, file: StaticString = #filePath, line: UInt = #line) throws -> ExportDocument {
        guard case .document(let d) = try XCTUnwrap(result, file: file, line: line).content else {
            XCTFail("not a document", file: file, line: line)
            throw XCTSkip()
        }
        return d
    }

    private func sections(_ d: ExportDocument) -> [String] {
        d.blocks.compactMap { if case .section(let s) = $0 { s } else { nil } }
    }

    private func group(_ title: String, in d: ExportDocument) -> [ExportBlock] {
        guard let start = d.blocks.firstIndex(of: .section(title)) else { return [] }
        let rest = d.blocks[(start + 1)...]
        let end = rest.firstIndex { if case .section = $0 { true } else { false } } ?? d.blocks.endIndex
        return Array(d.blocks[(start + 1)..<end])
    }

    private func hero(_ d: ExportDocument) throws -> ExportHero {
        guard case .hero(let h)? = d.blocks.first else { throw XCTSkip("no hero first") }
        return h
    }

    private let newParts = ["Pulse", "The coach’s read", "Style", "You and Sam", "Small talk", "Signature phrases"]
    private let olderParts = ["By the numbers", "Topics", "Often with", "What you confirmed", "How you two talk", "Next time I see Sam", "Tasks", "Meetings"]

    // MARK: The full person

    func testTheProfileIsThePersonPageAsBlocks() throws {
        let tools = world.tools()
        let page = try XCTUnwrap(tools.personPage("id-sam"))
        let d = try document(tools.exportPersonProfile("id-sam"))
        XCTAssertEqual(sections(d), newParts + olderParts)

        let h = try hero(d)
        XCTAssertEqual([h.label, h.archetype, h.line], ["How Sam works", "The Auditor", page.archetype?.line])
        XCTAssertEqual(h.powers, [ExportFact("Superpower", "Finds the weak number in a plan before it costs money."),
                                  ExportFact("Kryptonite", "A number that you cannot source. Sam stops listening there.")])

        // The Pulse: the page's weeks, a month under the first week of each, the state, and the three facts.
        guard case .weeks(let weeks)? = group("Pulse", in: d).first else { return XCTFail("no weeks") }
        XCTAssertEqual(weeks.counts, page.pulse?.weeks)
        XCTAssertEqual(weeks.state, "In rhythm · 11 weeks in a row")
        XCTAssertEqual(weeks.stateTone, .good)
        XCTAssertEqual(weeks.labels.count, 7)
        XCTAssertEqual(weeks.labels.first?.index, 0)
        XCTAssertEqual(weeks.facts.map(\.label), ["your usual rhythm", "longest gap, in July", "first met"])
        XCTAssertEqual(weeks.facts.map(\.value), ["Each week", "3 weeks", "Jun 2026"])
        XCTAssertEqual(group("Pulse", in: d).last, .pageBreak, "the read opens the next page")

        // The read: each point's words, what to try, and its moments as the day and the person's own words.
        guard case .read(let read)? = group("The coach’s read", in: d).first else { return XCTFail("no read") }
        XCTAssertEqual(read.headline, world.samRead.headline)
        XCTAssertEqual(read.sections.map(\.title), ["How Sam thinks", "How Sam engages", "How to engage Sam", "What Sam expects", "Watch out for"])
        func day(_ call: String) -> String { tools.exportDay(world.record(call).start) }
        XCTAssertEqual(read.sections[0].points[0].proofs, ["\(day("c1")) · “What does that compare with?”", "\(day("c4")) · “Against which quarter?”",
                                                           "\(day("c9")) · “So what was it before?”"])
        XCTAssertNil(read.sections[0].points[0].say)
        XCTAssertEqual(read.sections[0].points[2].proofs, ["\(day("c5")) · “Okay, that I did not have. Then yes.”", "\(day("c12")) · “You said that already.”"],
                       "a moment whose line is gone is left out")
        XCTAssertEqual(read.sections[2].points[0].say, "We are 4 points over plan, against 2 last quarter. Do you want the detail?")
        XCTAssertEqual(read.sections[2].points[0].proofs, ["\(day("c1")) · “Good, that is all I needed.”"])
        XCTAssertEqual(read.sections.flatMap(\.points).map(\.text), world.samRead.sections.flatMap(\.points).map(\.text))

        // Style and "You and Sam".
        guard case .dials(let dials, let name)? = group("Style", in: d).first else { return XCTFail("no dials") }
        XCTAssertEqual(name, "Sam")
        XCTAssertEqual(dials.map(\.left), ["Answer first", "Big picture", "Decides in the room", "Upside first", "Says no plainly", "Short turns"])
        XCTAssertEqual(dials.map(\.value), page.dials.map(\.person))
        XCTAssertEqual(dials.map(\.owner), page.dials.map(\.owner))
        XCTAssertEqual(dials.map(\.leans), [.left, .right, .right, .right, .left, .none])
        XCTAssertEqual(group("You and Sam", in: d), [
            .pairs([ExportPair(differs: true, text: "You open with the path. Sam asks for the answer first.", tip: page.pairs[0].tip),
                    ExportPair(differs: true, text: "You decide in the room. Sam asks for time to decide.", tip: page.pairs[1].tip),
                    ExportPair(differs: false, text: "You both say no plainly.", tip: page.pairs[2].tip)]),
            .split(ExportSplit(left: try XCTUnwrap(page.talk?.share).you, right: try XCTUnwrap(page.talk?.share).them, leftLabel: "You 34%", rightLabel: "Sam 66%",
                               caption: "Of the talk in your 1:1s")),
            .tiles([ExportTile("2 · 4", "cut-ins an hour", note: "you · Sam"), ExportTile("1 · 3", "questions a call", note: "you · Sam")]),
        ])

        // Small talk with the day each was said, and the phrases by their rank.
        XCTAssertEqual(group("Small talk", in: d), [
            .list([ExportItem("Sam's daughter plays in the cup final on Saturday.", trailing: day("c0")),
                   ExportItem("Sam goes to Italy in March, two weeks in Puglia.", trailing: day("c1")),
                   ExportItem("Sam moved to a new house in October.", trailing: day("c5")),
                   ExportItem("Sam got a puppy, a beagle called Otto.", trailing: day("m0"))], .bullet),
            .text("Only what Sam said in a call.", .note)])
        guard case .phrases(let phrases)? = group("Signature phrases", in: d).first else { return XCTFail("no phrases") }
        XCTAssertEqual(phrases.map(\.text), PersonPageDataTests.samPhrases)
        XCTAssertEqual(phrases.map(\.count), page.phrases.map(\.count))
        XCTAssertEqual(phrases.map(\.weight), [1, 2, 2, 3, 3, 3])

        // The Pulse has the weeks: the older chart of the same weeks is gone. "You and Sam" has the cut-ins and the
        // questions: the older table keeps the rows that part does not have.
        let talk = group("How you two talk", in: d)
        XCTAssertFalse(talk.contains { if case .charts = $0 { true } else { false } })
        guard case .table(let table)? = talk.first(where: { if case .table = $0 { true } else { false } }) else { return XCTFail("no table") }
        XCTAssertEqual(table.rows.map { $0.first?.shown() }, ["Speaks first", "Usual reply"])
        guard case .text(let together, .body)? = talk.first else { return XCTFail("no summary line") }
        XCTAssertTrue(together.hasPrefix("32 calls together"), together)
        // The read has the habits with their moments: the older list of them is gone, and what the owner confirmed stays.
        XCTAssertEqual(group("What you confirmed", in: d), [.list([ExportItem("Sam leads the platform budget")], .bullet)])
        XCTAssertFalse(d.allText.contains("How they think"))
        for never in ["id-sam", "Speaker ", "Not known", "NOTE"] { XCTAssertFalse(d.allText.contains { $0.contains(never) }, never) }
    }

    func testTheExportOfARequestIsTheSameFile() throws {
        let tools = world.tools()
        XCTAssertEqual(tools.export(ExportRequest(kind: .personProfile, item: "id-sam")), tools.exportPersonProfile("id-sam"))
        // By the name, as the People list opens the page, and by the id of the record Sam took in.
        XCTAssertEqual(tools.exportPersonProfile("Sam Carter"), tools.exportPersonProfile("id-sam"))
    }

    // MARK: What each switch hides

    func testAPersonWhoKeepsNoReadGetsOnlyThePulse() throws {
        let d = try document(world.tools().exportPersonProfile("id-dana"))
        XCTAssertEqual(sections(d).first, "Pulse")
        for part in ["The coach’s read", "Style", "You and Dana", "Small talk", "Signature phrases", "How to present to Dana"] {
            XCTAssertFalse(sections(d).contains(part), part)
        }
        XCTAssertNil(try hero(d).archetype)
        for words in ["Theo", "circle back", "Dana READ", "Dana FACT", "Answer first"] { XCTAssertFalse(d.allText.contains { $0.contains(words) }, words) }
    }

    func testWithTheReadsOffTheCoachsPartsGoAndTheCountsStay() throws {
        let d = try document(world.tools(personas: false).exportPersonProfile("id-sam"))
        XCTAssertNil(try hero(d).archetype)
        XCTAssertEqual(try hero(d).powers, [])
        XCTAssertEqual(Array(sections(d).prefix(4)), ["Pulse", "You and Sam", "Signature phrases", "By the numbers"], "small talk goes with the reads")
        for words in ["Puglia", "Otto", "cup final", "Only what Sam said"] { XCTAssertFalse(d.allText.contains { $0.contains(words) }, words) }
        // The same for extras that hold small talk: the document's own rule, not only the page's.
        let given = try document(world.tools(personas: false).exportPersonProfile("id-sam", extras: PersonExportExtras(smallTalk: [ExportItem("Sam got a puppy.", trailing: nil)])))
        XCTAssertFalse(sections(given).contains("Small talk"))
        let both = group("You and Sam", in: d)
        XCTAssertEqual(both.count, 2, "the split and the tiles, without the sentences from the habits")
        XCTAssertFalse(d.blocks.contains(.pageBreak))
        for words in ["The Auditor", world.samRead.headline, "Try:", "You open with the path", "Answer first", "No dot"] {
            XCTAssertFalse(d.allText.contains { $0.contains(words) }, words)
        }
    }

    func testWithSmallTalkOffThePDFHasNone() throws {
        let d = try document(world.tools(smallTalk: false).exportPersonProfile("id-sam"))
        XCTAssertEqual(sections(d), newParts.filter { $0 != "Small talk" } + olderParts)
        XCTAssertFalse(d.allText.contains { $0.contains("Puglia") || $0.contains("Otto") })
    }

    func testTwoPeopleOfOneNameAndTheOwner() throws {
        let lee = try document(world.tools().exportPersonProfile("id-lee1"))
        XCTAssertEqual(lee.blocks[1], .text("Two saved people have this name, so the numbers by name count both.", .note))
        XCTAssertEqual(sections(lee).first, "Pulse")
        XCTAssertFalse(sections(lee).contains("You and Lee") || sections(lee).contains("Style"), "\(sections(lee))")

        // The owner's own page has none of the new parts: no Pulse, and the owner's read is not in a file about the owner.
        let own = try document(world.tools().exportPersonProfile("id-owner"))
        XCTAssertEqual(sections(own), ["By the numbers", "Often with", "Tasks", "Meetings"])
        XCTAssertFalse(own.allText.contains { $0.contains("short written plan") })
        XCTAssertNil(try hero(own).archetype)
    }

    func testAVoiceWithNoSavedPersonHasThePulseOfItsMeetings() throws {
        let voice = VoiceProfile(name: "Pat Moss", isOwner: false, embeddings: [])
        let tools = ChatTools(records: world.records, owner: PersonPageWorld.owner, paths: world.paths, people: world.people, profiles: [voice],
                              settings: ToolSettings(), now: PersonPageWorld.now)
        let d = try document(tools.exportPersonProfile("Pat Moss"))
        guard case .weeks(let weeks)? = group("Pulse", in: d).first else { return XCTFail("no weeks: \(sections(d))") }
        XCTAssertEqual(weeks.counts.reduce(0, +), 2, "the vendor day and the all hands")
        XCTAssertFalse(sections(d).contains("You and Pat"), "what was read about one person needs a saved person")
    }

    func testAMeetingThatLeftGivesNoProofAndNoFact() throws {
        let d = try document(world.tools(leaving: ["c1", "c5"]).exportPersonProfile("id-sam"))
        guard case .read(let read)? = group("The coach’s read", in: d).first else { return XCTFail("no read") }
        XCTAssertEqual(read.sections[0].points[0].proofs.count, 2)
        XCTAssertEqual(read.sections[2].points[0].proofs, [], "the point still shows, with what to try")
        XCTAssertNotNil(read.sections[2].points[0].say)
        XCTAssertFalse(d.allText.contains { $0.contains("Puglia") || $0.contains("new house") })
    }

    // MARK: The words of a proof

    func testALongLineIsCutAtAWordAndAnOldDayHasItsYear() {
        let tools = world.tools()
        let long = Array(repeating: "the carrier schedule moved again", count: 8).joined(separator: " ")
        func proof(_ words: String, daysAgo: Double) -> String {
            tools.exportProof(PersonPageData.Proof(callID: "c0", at: 0, day: PersonPageWorld.now.addingTimeInterval(-daysAgo * 86_400), words: words, link: nil))
        }
        let line = proof(long, daysAgo: 3)
        XCTAssertTrue(line.hasSuffix("…”"), line)
        XCTAssertLessThanOrEqual(line.count, 140)
        XCTAssertFalse(line.contains(" …"), "cut at the end of a word")
        XCTAssertEqual(proof("  As of\nwhen?  ", daysAgo: 3), "\(tools.exportDay(PersonPageWorld.now.addingTimeInterval(-3 * 86_400))) · “As of when?”")
        let old = PersonPageWorld.now.addingTimeInterval(-400 * 86_400)
        XCTAssertEqual(tools.exportDay(old), tools.shortDay(old), "a day of last year says its year")
        XCTAssertFalse(tools.exportDay(PersonPageWorld.now.addingTimeInterval(-30 * 86_400)).contains("20"))
    }

    // MARK: The samples

    func testTheSampleOfAFullPerson() throws {
        let result = try XCTUnwrap(world.tools().exportPersonProfile("id-sam"))
        let d = try document(result)
        XCTAssertEqual(sections(d).count, 14, "every part is filled")
        XCTAssertEqual(try hero(d).figures.first?.value, "34")
        XCTAssertEqual(try hero(d).figures.first?.note, "spoke in 33, only invited to 1")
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
        let result = try XCTUnwrap(world.tools().exportPersonProfile("id-ana"))
        let d = try document(result)
        XCTAssertNil(try hero(d).archetype)
        XCTAssertEqual(try hero(d).figures.first?.value, "3")
        XCTAssertEqual(sections(d), ["Pulse", "You and Ana", "By the numbers", "Topics", "Often with", "How you two talk", "Meetings"])
        XCTAssertFalse(d.blocks.contains(.pageBreak))
        XCTAssertFalse(d.allText.contains { $0.contains("OLDER READ") || $0.contains("needs more calls") }, "a read in the older style, and the app's own line")
        guard case .weeks(let weeks)? = group("Pulse", in: d).first else { return XCTFail("no weeks") }
        XCTAssertEqual(weeks.facts, [ExportFact("first met", "Dec 2026")])
        XCTAssertNil(weeks.state)
        let layout = PDFComposer.layout(d, page: .letter)
        XCTAssertLessThanOrEqual(layout.pages.count, 2)
        for page in layout.pages.dropLast() { XCTAssertNotEqual(page.content.last?.text, "Your talk share", "the line over the bars alone at a page's foot") }
        ExportSamples.write(result, "person-thin.pdf")
    }
}
