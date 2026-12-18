import XCTest
@testable import MossadCore

/// `read_person` gives the person page's new parts in words, from the page's one maker: only where the coach's
/// read of a person shows for that place, and never the small talk.
final class ReadPersonPageTests: XCTestCase {
    private var world: PersonPageWorld!

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func read(_ person: String, personas: Bool = true, sections: [String]? = nil) -> String {
        var input: [String: Any] = ["person": person]
        if let sections { input["sections"] = sections }
        return world.tools(personas: personas).run("read_person", input: input)
    }

    /// The first words of each new part.
    private let newParts = ["How Sam works", "Superpower:", "Kryptonite:", "Style", "Leans to:", "You and Sam:", "Pulse:", "Signature phrases", "The coach's read"]
    private let smallTalk = ["Puglia", "Italy", "cup final", "new house", "Otto", "puppy", "Theo", "small talk", "Small talk", "the race", "daughter"]

    func testAFullPersonHasEachNewPartInWords() {
        let text = read("id-sam")
        XCTAssertTrue(text.contains("How Sam works (the coach's archetype, from 9 calls): The Auditor. Sam checks the numbers before the story."), text)
        XCTAssertTrue(text.contains("Superpower: Finds the weak number in a plan before it costs money."))
        XCTAssertTrue(text.contains("Kryptonite: A number that you cannot source. Sam stops listening there."))
        XCTAssertTrue(text.contains("Stands on: Needs numbers (9 calls), Downside first (6 calls), Asks for time (6 calls)"))

        // The dials in words; a dial with no dot is left out.
        XCTAssertTrue(text.contains("Style, from Sam's own moments:\n- Leans to: answer first, not path first\n- Leans to: detail, not big picture\n"
                                    + "- Leans to: takes time, not decides in the room\n- Leans to: downside first, not upside first\n"
                                    + "- Leans to: says no plainly, not says no later"), text)
        XCTAssertFalse(text.contains("hort turns") || text.contains("ong turns"), "pace is not known")

        XCTAssertTrue(text.contains("You and Sam:\n- You open with the path. Sam asks for the answer first. Tip: Say your answer in one sentence, then give the path.\n"
                                    + "- You decide in the room. Sam asks for time to decide."), text)
        XCTAssertTrue(text.contains("- You both say no plainly."))

        XCTAssertTrue(text.contains("Pulse: In rhythm · 11 weeks in a row | your usual rhythm: Each week | longest gap, in July: 3 weeks | first met: Jun 2026"), text)
        XCTAssertTrue(text.contains("Signature phrases (what Sam says much more often than the other people in your meetings): "
                                    + "\u{201C}end of the day\u{201D} 40 times, \u{201C}what's the ask\u{201D} 16 times"), text)

        // The read of now: its sections, what to try, and how many moments stand behind a point. No quote.
        XCTAssertTrue(text.contains("The coach's read (from 30 calls): Sam trusts a claim only after she sees what it was measured against"), text)
        XCTAssertTrue(text.contains("How Sam thinks:\n- Sam tests a new idea by asking what it compares with. Until she has a baseline, she treats the idea as a guess. "
                                    + "(in 9 of 30 calls, 3 moments)"), text)
        XCTAssertTrue(text.contains("She does not change it when the same point comes back louder. (in 4 of 30 calls, 2 moments)"), "the moment whose line is gone is not counted")
        XCTAssertTrue(text.contains("She asks for the path when she wants it. Try: We are 4 points over plan, against 2 last quarter. Do you want the detail? "
                                    + "(in 3 of 30 calls, 1 moment)"), text)
        for quote in ["What does that compare with?", "Against which quarter?", "Good, that is all I needed."] { XCTAssertFalse(text.contains(quote), quote) }
        // What was there before stays.
        for old in ["person_id: id-sam | Sam Carter", "Next time I see Sam:", "By the numbers:", "Meetings (newest first", "How you two talk:", "Voice:"] {
            XCTAssertTrue(text.contains(old), old)
        }
    }

    func testThePhrasesAreNotCountedWhileACallRecords() throws {
        XCTAssertFalse(try XCTUnwrap(world.tools().toolPage(of: "id-sam")).phrases.isEmpty)
        var live = CallRecord(id: "live", platform: .meet, bundleID: "b", start: PersonPageWorld.now.addingTimeInterval(-600), end: PersonPageWorld.now, status: .recording)
        live.calendarTitle = "Budget"
        let tools = world.tools(records: world.records + [live])
        // The count reads every meeting: it never starts during a call. The rest of the page is as it is.
        let page = try XCTUnwrap(tools.toolPage(of: "id-sam"))
        XCTAssertEqual(page.phrases, [])
        XCTAssertNotNil(page.read)
        let text = tools.run("read_person", input: ["person": "id-sam"])
        XCTAssertFalse(text.contains("Signature phrases (what Sam says"), text)
        XCTAssertTrue(text.contains("Signature phrases: not counted while a call records."), text)
        XCTAssertTrue(text.contains("The coach's read"))
        XCTAssertFalse(read("id-sam").contains("not counted while a call records"), "with no call, the phrases are there")
    }

    func testSmallTalkIsNeverGiven() {
        for (person, personas) in [("id-sam", true), ("id-sam", false), ("id-dana", true), ("id-samold", true), ("Sam Carter", true)] {
            let text = read(person, personas: personas)
            for words in smallTalk { XCTAssertFalse(text.contains(words), "\(person): \(words)") }
        }
        let tool = ChatTools.peopleDefinitions.first { $0.name == "read_person" }
        XCTAssertFalse(tool?.description.localizedCaseInsensitiveContains("small talk") ?? true)
        XCTAssertTrue(tool?.description.contains("archetype") ?? false, "the description names the new parts")
        // The tool never reads the small talk file: one that does not decode changes nothing.
        try? Data("not json".utf8).write(to: SmallTalkStore(paths: world.paths).url("id-sam"))
        XCTAssertTrue(read("id-sam").contains("How Sam works"))
    }

    func testTheNewPartsShowOnlyWhereTheCardShows() {
        // The switch for this place off: as for the card, none of them, the Pulse too.
        let off = read("id-sam", personas: false)
        for part in newParts { XCTAssertFalse(off.contains(part), "reads off: \(part)") }
        XCTAssertFalse(off.contains("The Auditor") || off.contains("end of the day"))
        XCTAssertTrue(off.contains("By the numbers:"), "the rest of the page stays")
        // A person who keeps no read, two saved people of one name, and the owner.
        for person in ["id-dana", "id-lee1", "id-lee2", "id-owner"] {
            let text = read(person)
            for part in ["works (the coach's archetype", "Superpower:", "Kryptonite:", "Style, from", "Leans to:", "Tip:", "Pulse:", "Signature phrases",
                         "The coach's read", "circle back"] {
                XCTAssertFalse(text.contains(part), "\(person): \(part)")
            }
            XCTAssertTrue(text.contains("person_id: \(person)"), "the person is read")
        }
        XCTAssertFalse(read("id-owner").contains("short written plan"), "the owner's own read is no part of this tool")
    }

    func testAThinPersonSaysWhatTheReadWaitsFor() {
        let ana = read("id-ana")
        XCTAssertTrue(ana.contains("The coach's read: not yet. Mossad needs more calls with Ana for a read: 3 of 5"), ana)
        XCTAssertFalse(ana.contains("OLDER READ"), "a read in the older style shows nowhere")
        XCTAssertFalse(ana.contains("How Ana works") || ana.contains("Style") || ana.contains("Signature phrases"))
        XCTAssertTrue(ana.contains("Pulse: first met: Dec 2026"), ana)
        XCTAssertTrue(read("id-lou").contains("The coach's read: not yet. The coach is reading your calls with Lou."))
    }

    func testAReadWithNoHeadlineStartsWithItsSections() throws {
        var memory = try CoachProfile.load(from: world.paths.coach)
        memory.people["Sam Carter"]?.brief?.headline = ""
        try memory.save(to: world.paths.coach)
        let text = read("id-sam")
        XCTAssertTrue(text.contains("The coach's read (from 30 calls):\nHow Sam thinks:\n- Sam tests a new idea"), text)
    }

    func testTheNewPartsAreOfTheOverview() {
        let meetings = read("id-sam", sections: ["meetings"])
        for part in newParts { XCTAssertFalse(meetings.contains(part), part) }
        XCTAssertTrue(read("id-sam", sections: ["overview"]).contains("How Sam works"))
    }

    func testAnotherAIAppGetsThemOnlyWithTheSwitchForItsPlace() throws {
        // The server reads the people from their file.
        try FileManager.default.createDirectory(at: world.paths.people, withIntermediateDirectories: true)
        try PeopleStore(directory: world.paths.people).replaceAll(world.people)
        let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"read_person","arguments":{"person":"id-sam"}}}"#
        let on = try XCTUnwrap(MCPServer(paths: world.paths, owner: PersonPageWorld.owner).handle(call))
        // The server reads the meetings from the folder and by the clock of now, so only the parts that need neither.
        for part in ["How Sam works", "Superpower:", "Leans to:", "You and Sam:", "The coach's read (from"] { XCTAssertTrue(on.contains(part), part) }
        let off = try XCTUnwrap(MCPServer(paths: world.paths, owner: PersonPageWorld.owner, personaTraits: false).handle(call))
        for part in newParts { XCTAssertFalse(off.contains(part), part) }
        XCTAssertTrue(off.contains("person_id: id-sam"))
        for text in [on, off] { for words in smallTalk { XCTAssertFalse(text.contains(words), words) } }
        let list = try XCTUnwrap(MCPServer(paths: world.paths, owner: PersonPageWorld.owner).handle(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        XCTAssertFalse(list.localizedCaseInsensitiveContains("small talk"), "no tool says that small talk exists")
    }
}
