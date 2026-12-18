import XCTest
@testable import MossadCore

/// A made-up profile for the tests of a person's read: Avery Webb owns it, and Sam Carter, Ana Ruiz, and Lee Park
/// are in the calls. Nothing is on disk.
struct ReadFixture {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let owner = "Avery Webb"

    static func person(_ name: String, owner: Bool = false, doNotProfile: Bool = false) -> Person {
        var p = Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: now)
        p.doNotProfile = doNotProfile
        return p
    }

    var avery = ReadFixture.person("Avery Webb", owner: true)
    var sam = ReadFixture.person("Sam Carter")
    var ana = ReadFixture.person("Ana Ruiz")
    var lee = ReadFixture.person("Lee Park")
    var more: [Person] = []
    var records: [CallRecord] = []
    var personas: [String: Persona] = [:]
    var ledger = PersonaLedger()
    var answers: [FindingAnswer] = []

    var people: [Person] { [avery, sam, ana, lee] + more }
    var saved: CoachPeople { CoachPeople(people: people) }
    var samID: String { sam.id.rawValue }

    static let long = "I would rather see what it did last time before we put more into it, because the plan only holds if the "
        + "first numbers were real, and if they were not then we are building on something that nobody checked, which is how "
        + "we got here before, so show me the earlier case and then I can say yes or no with a clear head today."

    /// One call. `lines`: the speaker and the words, 20 s apart; a line of 20 words or more lasts `seconds`.
    @discardableResult
    mutating func call(_ id: String, daysAgo: Double, title: String = "Freight plan", lines: [(String, String)], seconds: Double = 400, read: Bool = true,
                       tags: [String] = []) -> CallRecord {
        let start = Self.now.addingTimeInterval(-daysAgo * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(3600), status: .written)
        r.customTitle = title
        r.tags = tags
        r.summary = "SUMMARY that must never be sent."
        var keys: [String: String] = [Self.owner: "me:A"]
        var t = 0.0
        for (who, text) in lines {
            if keys[who] == nil { keys[who] = "them:\(Character(UnicodeScalar(UInt8(65 + keys.count))))" }
            let key = keys[who]!.split(separator: ":")
            let length = text.split(separator: " ").count >= 20 ? seconds : 4
            r.utterances.append(Utterance(track: key[0] == "me" ? .me : .them, speakerLabel: String(key[1]), start: t, end: t + length, text: text))
            t += length + 2
        }
        for (name, key) in keys { r.speakerNames[key] = name }
        records.append(r)
        if read { ledger.calls[id] = "read" }
        return r
    }

    /// The usual call of a person: the owner proposes, the person answers at length, the owner replies, the person
    /// closes with a short line.
    @discardableResult
    mutating func usual(_ id: String, daysAgo: Double, with name: String = "Sam Carter", title: String = "Freight plan", subject: String = "the new carrier",
                        answer: String = ReadFixture.long, read: Bool = true) -> CallRecord {
        call(id, daysAgo: daysAgo, title: title, lines: [
            (Self.owner, "I propose that we go ahead with \(subject) next month."),
            (name, answer),
            (Self.owner, "That is fair, I can bring it."),
            (name, "Yep."),
        ], read: read)
    }

    /// The persona step kept line `line` of a call as a moment of a habit.
    mutating func keep(_ r: CallRecord, line: Int = 1, of person: Person? = nil, _ dimension: String = "evidence", _ value: String = "earlier_case",
                       strength: PersonaEvidence.Strength = .clear) {
        let id = (person ?? sam).id.rawValue
        var persona = personas[id] ?? Persona(person: id, updated: Self.now)
        persona.evidence.append(PersonaEvidence(callID: r.id, date: r.start, pointer: PersonaPointer(callID: r.id, utterance: r.utterances[line]), dimension: dimension,
                                                value: value, strength: strength, role: .decides, setting: PersonaExtractor.setting(r, owner: Self.owner),
                                                series: PersonaExtractor.seriesKey(r.title)))
        personas[id] = persona
    }

    func context(facts: [MeetingFacts]? = nil) -> PersonReadEvidence.Context {
        PersonReadEvidence.Context(records: records, personas: Array(personas.values), ledger: ledger, saved: saved, owner: Self.owner,
                                   facts: facts ?? records.map { MeetingFacts(record: $0, owner: Self.owner) }, answers: answers)
    }

    func evidence(of person: Person? = nil, profile: CoachProfile = CoachProfile()) -> PersonReadEvidence? {
        PersonReadEvidence.build(person: (person ?? sam).id.rawValue, context: context(), profile: profile)
    }

    /// Sam over the bar: 6 calls on 6 days in two series, each with a kept moment of one habit.
    static func samOverTheBar() -> ReadFixture {
        var f = ReadFixture()
        for i in 0..<6 {
            let r = f.usual("s\(i)", daysAgo: Double(10 + i * 7), title: i.isMultiple(of: 2) ? "Freight plan" : "Hiring sync", subject: "subject \(i)")
            f.keep(r)
        }
        return f
    }
}

final class PersonReadEvidenceTests: XCTestCase {
    // MARK: Who gets a read

    func testTheBarIsFiveCallsOnFiveDaysWithHalfAnHourOfTheirOwnTalk() {
        XCTAssertTrue(PersonReadBar(calls: 5, days: 5, talkSeconds: 1800).isMet)
        XCTAssertNil(PersonReadBar(calls: 5, days: 5, talkSeconds: 1800).line(first: "Sam"))
        let few = PersonReadBar(calls: 3, days: 3, talkSeconds: 4000)
        XCTAssertFalse(few.isMet)
        XCTAssertEqual(few.line(first: "Sam"), "Mossad needs more calls with Sam for a read: 3 of 5")
        let oneDay = PersonReadBar(calls: 6, days: 2, talkSeconds: 4000)
        XCTAssertFalse(oneDay.isMet)
        XCTAssertEqual(oneDay.line(first: "Sam"), "Mossad needs calls with Sam on more days for a read: 2 of 5")
        let quiet = PersonReadBar(calls: 6, days: 6, talkSeconds: 12 * 60 + 30)
        XCTAssertFalse(quiet.isMet)
        XCTAssertEqual(quiet.line(first: "Sam"), "Mossad needs to hear more of Sam for a read: 12 of 30 minutes")
    }

    func testAReadCallIsOneThePersonaStepReadWithThePersonAsASubject() {
        var f = ReadFixture()
        f.usual("a", daysAgo: 3)
        f.usual("b", daysAgo: 3.01)
        f.usual("c", daysAgo: 5, read: false)
        f.call("d", daysAgo: 6, lines: [(ReadFixture.owner, ReadFixture.long), ("Sam Carter", "Yes, fine by me.")])
        f.usual("e", daysAgo: 7, with: "Ana Ruiz")
        let c = f.context()
        let bar = c.bar(of: f.samID)
        XCTAssertEqual(bar.calls, 2, "not the call the step did not read, not the call with under 60 words, not Ana's")
        XCTAssertEqual(bar.days, 1)
        XCTAssertEqual(bar.talkSeconds, 808, accuracy: 0.1, "two long lines and two short ones")
        XCTAssertEqual(c.bar(of: f.ana.id.rawValue).calls, 1)
        XCTAssertEqual(c.bar(of: "nobody"), PersonReadBar(calls: 0, days: 0, talkSeconds: 0))
        XCTAssertNil(PersonReadEvidence.build(person: "nobody", context: c, profile: CoachProfile()))
    }

    func testTheOwnerAndAPersonWhoKeepsNoReadGetNoPack() {
        var f = ReadFixture()
        f.lee = ReadFixture.person("Lee Park", doNotProfile: true)
        for i in 0..<6 { f.call("g\(i)", daysAgo: Double(i + 1), lines: [(ReadFixture.owner, ReadFixture.long), ("Lee Park", ReadFixture.long), ("Sam Carter", ReadFixture.long)]) }
        let c = f.context()
        XCTAssertEqual(c.people, [f.samID])
        XCTAssertNil(PersonReadEvidence.build(person: f.avery.id.rawValue, context: c, profile: CoachProfile()))
        XCTAssertNil(PersonReadEvidence.build(person: f.lee.id.rawValue, context: c, profile: CoachProfile()))
    }

    // MARK: The conversations

    func testAOneToOneIsTheWholeCallAndEachLineOfThePersonHasItsId() throws {
        let f = ReadFixture.samOverTheBar()
        let e = try XCTUnwrap(f.evidence())
        XCTAssertTrue(e.bar.isMet)
        XCTAssertEqual(e.conversations.map(\.call.id), ["s0", "s1", "s2", "s3", "s4", "s5"], "the newest call first")
        XCTAssertEqual(e.conversations.map(\.call.handle), ["C6", "C5", "C4", "C3", "C2", "C1"], "C1 is the oldest read call")
        let newest = e.conversations[0]
        XCTAssertEqual(newest.call.setting, .oneOnOne)
        XCTAssertEqual(newest.call.people, 2)
        XCTAssertEqual(newest.lines, [
            PersonReadEvidence.Line(who: "Owner", text: "I propose that we go ahead with subject 0 next month.", id: nil),
            PersonReadEvidence.Line(who: "P1", text: ReadFixture.long, id: "C6L1"),
            PersonReadEvidence.Line(who: "Owner", text: "That is fair, I can bring it.", id: nil),
            PersonReadEvidence.Line(who: "P1", text: "Yep.", id: "C6L2"),
        ])
        XCTAssertEqual(e.table.count, 12, "every line of the person, a short one too")
        XCTAssertEqual(e.table["C6L2"]?.call.handle, "C6")
        XCTAssertEqual(e.table["C1L1"]?.call.day, Int((ReadFixture.now.timeIntervalSince1970 - 45 * 86_400) / 86_400))
        XCTAssertEqual(Set(e.calls.map(\.seriesHandle)), ["S1", "S2"])
        XCTAssertEqual(e.left, 0)
        XCTAssertTrue(e.canStand)
        // The pointer finds the line again in the record: the page's proof.
        let record = try XCTUnwrap(f.records.first { $0.id == "s5" })
        XCTAssertEqual(e.table["C1L1"]?.pointer.utterance(in: record, person: f.samID, saved: f.saved)?.text, ReadFixture.long)
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertTrue(text.contains("### C6 | \(PersonReadEvidence.dayText(newest.call.day)) | S1 | 1:1 with the Owner, the whole call\nOwner: I propose that we go ahead with subject 0 next month.\nP1 [C6L1]: I would rather see"), String(text.prefix(1500)))
        XCTAssertTrue(text.contains("\nP1 [C6L2]: Yep.\n\n### C5 | "))
        XCTAssertTrue(text.contains("Below are all 6 calls in which P1 speaks."))
        XCTAssertEqual(newest.characters, PersonReadPrompt.conversationText(newest).count + 2)
    }

    func testOfAGroupCallThePartsAroundThePersonsLinesWithWhatWasSaidBeforeAndAfter() throws {
        var f = ReadFixture.samOverTheBar()
        var lines: [(String, String)] = []
        for i in 0..<40 {
            if i == 10 || i == 30 {
                lines.append(("Sam Carter", ReadFixture.long + " Line \(i)."))
            } else {
                lines.append(([ReadFixture.owner, "Ana Ruiz", "Lee Park"][i % 3], i == 9 ? "Thanks, Lee. Sam, Ana Ruiz and Kit Moss want it. Line 9." : "Line \(i) of the talk."))
            }
        }
        f.more = [ReadFixture.person("Kit Moss")]
        f.call("g", daysAgo: 1, title: "Staff", lines: lines)
        let e = try XCTUnwrap(f.evidence())
        let group = try XCTUnwrap(e.conversations.first)
        XCTAssertEqual(group.call.id, "g")
        XCTAssertEqual(group.call.setting, .group)
        XCTAssertEqual(group.call.people, 4)
        let shown = group.lines.map { $0?.text.components(separatedBy: " Line ").last ?? $0?.text }
        XCTAssertEqual(group.lines.count, 21, "6 lines before and 3 after each line of the person, and one gap")
        XCTAssertEqual(group.lines.first??.text, "Line 4 of the talk.")
        XCTAssertNil(group.lines[10], "a gap: \(shown)")
        XCTAssertEqual(group.lines[11]?.text, "Line 24 of the talk.")
        XCTAssertEqual(group.lines.last??.text, "Line 33 of the talk.")
        XCTAssertEqual(group.lines.compactMap { $0?.id }, ["C7L1", "C7L2"])
        // The other people of a group have a handle each, by who speaks first, in the words of a line too. A person
        // who is named and not in the call is a bare "Other".
        XCTAssertEqual(group.lines[0], PersonReadEvidence.Line(who: "Other 1", text: "Line 4 of the talk.", id: nil))
        XCTAssertEqual(group.lines[1]?.who, "Other 2")
        XCTAssertEqual(group.lines[2]?.who, "Owner")
        XCTAssertEqual(group.lines[5]?.text, "Thanks, Other 2. P1, Other 1 and Other want it. Line 9.")
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertTrue(text.contains(" | S3 | group of 4, the parts in which P1 takes part\nOther 1: Line 4 of the talk."), String(text.prefix(1200)))
        XCTAssertTrue(text.contains("Line 13 of the talk.\n...\nOwner: Line 24 of the talk."))
        for word in ["Lee", "Ana", "Kit", "Moss", "Staff", "Carter"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testALongLineOfAnotherPersonKeepsItsStartAndItsEndAndThePersonsLineIsWhole() throws {
        let long = String(repeating: "a", count: 600) + String(repeating: "b", count: 1_000) + String(repeating: "c", count: 1_000)
        let cut = PersonReadEvidence.shortened(long)
        XCTAssertEqual(cut, String(repeating: "a", count: 500) + " [...] " + String(repeating: "c", count: 1_000))
        XCTAssertEqual(PersonReadEvidence.shortened("Short."), "Short.")
        var f = ReadFixture.samOverTheBar()
        f.call("x", daysAgo: 1, lines: [(ReadFixture.owner, long), ("Sam Carter", ReadFixture.long + " " + long)])
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.conversations[0].lines[0]?.text, cut)
        XCTAssertEqual(e.conversations[0].lines[1]?.text, ReadFixture.long + " " + long, "the person's own words are never cut")
    }

    func testTheProviderSeesHandlesAndNoNameNoTitleNoSummary() throws {
        var f = ReadFixture()
        for i in 0..<6 {
            f.call("s\(i)", daysAgo: Double(10 + i * 7), title: "Zephyr rollout", lines: [
                (ReadFixture.owner, "Sam, I propose that we go ahead with it, and Lee Park agrees."),
                ("Sam Carter", "Avery, " + ReadFixture.long + " Ask Ana Ruiz and Lee Park as well."),
                ("Ana Ruiz", "Sam Carter is right about that, Avery."),
                ("Sam Carter", "Yep."),
            ])
        }
        var profile = CoachProfile()
        profile.facts = [CoachFact(kind: .relationship, text: "Sam reports to Avery Webb.", date: ReadFixture.now, person: f.samID)]
        let e = try XCTUnwrap(f.evidence(profile: profile))
        let text = PersonReadPrompt.writerUser(e) + PersonReadPrompt.writerSystem
        for word in ["Carter", "Avery", "Webb", "Ana", "Ruiz", "Lee", "Park", "Zephyr", "rollout", "SUMMARY"] {
            XCTAssertFalse(text.contains(word), word)
        }
        // The person's first name is on one line, so that a point can say "he" or "she"; every other line says P1.
        XCTAssertEqual(text.components(separatedBy: "Sam").count, 2)
        XCTAssertTrue(text.contains("\nP1's first name: Sam. It is here only so that you can write \"he\" or \"she\" for P1. Write \"P1\" in your sentences.\n"))
        XCTAssertTrue(text.contains("Owner: P1, I propose that we go ahead with it, and Other agrees."))
        XCTAssertTrue(text.contains("Other: P1 is right about that, Owner."), "one other voice needs no number")
        XCTAssertTrue(text.contains("P1 [C1L1]: Owner, I would rather see"))
        XCTAssertTrue(text.contains("- P1 reports to Owner."))
        XCTAssertTrue(text.contains(" | S1 | group of 3, the parts in which P1 takes part"))
        XCTAssertEqual(e.name, "Sam Carter", "the name stays in code")
        XCTAssertTrue(e.names.contains("Ana Ruiz"))
        XCTAssertFalse(e.names.contains("Sam Carter"))
    }

    func testTheNamesOfACallAreReplacedInOnePassAsThePersonaStepReplacesThem() {
        let names = [("Sam Carter", "P1"), ("Sam", "P1"), ("Ana Ruiz", "Other 1"), ("Ana", "Other 1"), ("Will", "Other 2"), ("Lee Park (ops)", "Other")]
        let replacer = PersonReadEvidence.Replacer(names)
        for text in ["SAM CARTER and Sam and sam, Ana Ruiz's plan, Ana.", "I will ask Will. Samuel and Anastasia stay.", "lee park (ops) said no.", "Nothing here.", ""] {
            XCTAssertEqual(replacer.apply(text), PersonaExtractor.replaceNames(text, names.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) }), text)
        }
        XCTAssertEqual(replacer.apply("SAM CARTER and Sam and sam, Ana Ruiz's plan."), "P1 and P1 and sam, Other 1's plan.")
        XCTAssertEqual(replacer.apply("I will ask Will."), "I will ask Other 2.")
        XCTAssertEqual(PersonReadEvidence.Replacer([]).apply("Sam stays."), "Sam stays.")
    }

    // MARK: The budget

    func testTheBudgetTakesTheNewestCallsWholeAndSaysHowManyOlderOnesAreNotInIt() throws {
        let f = ReadFixture.samOverTheBar()
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(PersonReadEvidence.packCharacters, 600_000)
        XCTAssertEqual(e.fitted(to: PersonReadEvidence.packCharacters), e, "all of it fits")
        let one = e.conversations[0].characters
        XCTAssertEqual(e.characters, e.conversations.map(\.characters).reduce(0, +))
        let four = e.fitted(to: e.conversations.prefix(4).map(\.characters).reduce(0, +) + one - 1)
        XCTAssertEqual(four.conversations.map(\.call.id), ["s0", "s1", "s2", "s3"], "a call that does not fit whole is not in it")
        XCTAssertEqual(four.left, 2)
        XCTAssertEqual(Set(four.table.keys), ["C6L1", "C6L2", "C5L1", "C5L2", "C4L1", "C4L2", "C3L1", "C3L2"], "a line of a call that is not in the pack cannot be cited")
        XCTAssertEqual(four.calls.count, 6, "the person still has 6 read calls")
        XCTAssertTrue(four.canStand)
        let text = PersonReadPrompt.writerUser(four)
        XCTAssertTrue(text.contains("P1 and the Owner: 6 calls read, on 6 days"))
        XCTAssertTrue(text.contains("Below are the newest 4 of these calls. The 2 older calls are not here."))
        XCTAssertFalse(text.contains("### C2 | "))
        XCTAssertLessThanOrEqual(four.characters, 5 * one)
        // Under 3 calls no pattern can stand.
        XCTAssertFalse(e.fitted(to: 2 * one + 10).canStand)
        XCTAssertEqual(e.fitted(to: 0).conversations.count, 0)
        XCTAssertEqual(four.fitted(to: 2 * one + 10).left, 4, "a second fit counts from the first")
        // The builder with a budget makes the same pack, and does not make the calls that are left out.
        let built = PersonReadEvidence.build(person: f.samID, context: f.context(), profile: CoachProfile(), budget: four.characters)
        XCTAssertEqual(built, four)
    }

    // MARK: The index

    func testTheIndexComesAfterTheConversationsAndNamesTheLinesCountedForAHabit() throws {
        var f = ReadFixture.samOverTheBar()
        for r in f.records.prefix(3) { f.keep(r, "decision", "asks_for_time") }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.habits.map(\.key), ["evidence|earlier_case", "decision|asks_for_time"])
        XCTAssertEqual(e.habits[0].lines, ["C6L1", "C5L1", "C4L1", "C3L1", "C2L1", "C1L1"], "the newest first")
        XCTAssertEqual(e.habits[1].lines, ["C6L1", "C5L1", "C4L1"], "a line can be counted for two habits")
        let text = PersonReadPrompt.writerUser(e)
        let parts = text.components(separatedBy: "\n## ").map { $0.components(separatedBy: "\n")[0] }
        XCTAssertEqual(parts, [
            "## Who and when", "The conversations, the newest call first", "Index: how P1 talks, in numbers", "Index: the habits that the earlier pass counted",
            "Your answer",
        ])
        XCTAssertTrue(text.contains("### How they decide: asks for time\nP1: 3 of 6 calls"))
        XCTAssertTrue(text.contains("\nCounted in: C6L1, C5L1, C4L1, C3L1, C2L1, C1L1."))
        // A line of a call that the budget left out is not named.
        let four = e.fitted(to: e.conversations.prefix(4).map(\.characters).reduce(0, +))
        XCTAssertTrue(PersonReadPrompt.writerUser(four).contains("\nCounted in: C6L1, C5L1, C4L1, C3L1."))
        XCTAssertTrue(text.hasSuffix("Cite only ids of P1's lines that are in the conversations above."))
    }

    func testTwelveLinesAtMostAreNamedForAHabit() throws {
        var f = ReadFixture()
        for i in 0..<20 { f.keep(f.usual("s\(i)", daysAgo: Double(i + 1))) }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.habits.first?.calls, 20)
        XCTAssertEqual(e.habits.first?.lines.count, 12)
        XCTAssertEqual(e.habits.first?.lines.first, "C20L1")
    }

    func testAHabitTheOwnerRefusedIsNotInThePack() throws {
        var f = ReadFixture.samOverTheBar()
        for r in f.records { f.keep(r, line: 3, "pace", "short_turns") }
        let trait = PersonaTrait.id(person: f.samID, dimension: "pace", value: "short_turns", condition: nil)
        let card = CoachFinding(id: "s0|trait|\(trait)", callID: "s0", date: ReadFixture.now, kind: .trait, text: "Sam keeps turns short.", skill: "", person: f.samID, trait: trait)
        f.answers = [FindingAnswer(card, verdict: .never, date: ReadFixture.now)]
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.habits.map(\.key), ["evidence|earlier_case"])
        XCTAssertFalse(PersonReadPrompt.writerUser(e).contains("short turns"))
    }

    // MARK: The numbers

    func testAHabitHasThisPersonsCountAndTheOtherPeoplesRate() throws {
        var f = ReadFixture.samOverTheBar()
        // Ana: 5 read calls, the habit in 2. Lee: 6 read calls, the habit in none. A third person has too few calls.
        for i in 0..<5 {
            let r = f.usual("a\(i)", daysAgo: Double(i + 1), with: "Ana Ruiz")
            if i < 2 { f.keep(r, of: f.ana) }
        }
        for i in 0..<6 {
            let r = f.usual("l\(i)", daysAgo: Double(i + 1), with: "Lee Park")
            f.keep(r, of: f.lee, "decision", "in_the_room")
        }
        f.more = [ReadFixture.person("Kit Moss")]
        for i in 0..<2 { f.keep(f.usual("k\(i)", daysAgo: Double(i + 1), with: "Kit Moss"), of: f.more[0]) }
        let e = try XCTUnwrap(f.evidence())
        let habit = try XCTUnwrap(e.habits.first)
        XCTAssertEqual(habit.calls, 6)
        XCTAssertEqual(habit.of, 6)
        XCTAssertEqual(habit.series, 2)
        XCTAssertEqual(habit.others, PersonReadEvidence.Others(people: 2, show: 1, medianRate: 0.4))
        XCTAssertEqual(habit.others?.isCommon, false)
        XCTAssertTrue(PersonReadPrompt.writerUser(e).contains("P1: 6 of 6 calls (6 in a 1:1, 0 in a group; 2 series). Other people: 1 of 2 show it, in 40% of their calls (median). P1: 100%."),
                      String(PersonReadPrompt.writerUser(e).components(separatedBy: "### ")[1].prefix(300)))
        // Lee's habit that Sam does not have is no line of Sam's pack; Lee's own pack compares it with Sam and Ana.
        let lees = try XCTUnwrap(f.evidence(of: f.lee))
        XCTAssertEqual(lees.habits.first?.others, PersonReadEvidence.Others(people: 2, show: 0, medianRate: nil))
        XCTAssertTrue(PersonReadPrompt.writerUser(lees).contains("Other people: 0 of 2 show it."))
    }

    func testWithNoOtherPersonTheNumbersOfOthersAreLeftOut() throws {
        let f = ReadFixture.samOverTheBar()
        let e = try XCTUnwrap(f.evidence())
        XCTAssertNil(e.habits.first?.others, "unknown, not nobody")
        XCTAssertTrue(PersonReadPrompt.writerUser(e).contains("Other people: no numbers yet."))
    }

    func testAHabitThatMostPeopleShowIsMarked() throws {
        var f = ReadFixture.samOverTheBar()
        for (n, p) in [f.ana, f.lee].enumerated() {
            for i in 0..<5 { f.keep(f.usual("o\(n)\(i)", daysAgo: Double(i + 1), with: p.displayName), of: p) }
        }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.habits.first?.others?.isCommon, true)
        XCTAssertTrue(PersonReadPrompt.writerUser(e).contains("Most people do this."))
    }

    func testTheTalkNumbersAreTheHistorysAndAnUnknownOneIsLeftOut() throws {
        var f = ReadFixture.samOverTheBar()
        f.more = ["Kit Moss", "Rae Lind"].map { ReadFixture.person($0) }
        for (n, p) in [f.ana, f.lee, f.more[0], f.more[1]].enumerated() {
            for i in 0..<5 { f.usual("o\(n)\(i)", daysAgo: Double(i + 1), with: p.displayName) }
        }
        let e = try XCTUnwrap(f.evidence())
        let share = try XCTUnwrap(e.talk.first { $0.metric == .talkShare })
        XCTAssertEqual(share.oneOnOne, true, "the calls are the owner and one other voice")
        XCTAssertEqual(share.meetings, 6)
        XCTAssertEqual(share.value, 0.98, accuracy: 0.01)
        XCTAssertEqual(share.people, 4)
        XCTAssertNotNil(share.others)
        XCTAssertNil(e.talk.first { $0.metric == .talkShare && $0.oneOnOne == false }, "no group call")
        XCTAssertTrue(PersonReadPrompt.writerUser(e).contains("- P1's share of the talk in a 1:1: 98% (the median of 6 calls). Other people: 98% (the median of 4 people)."),
                      PersonReadPrompt.writerUser(e).components(separatedBy: "## Index")[1])
        // Fewer than three people to compare with: the person's number stands alone.
        let alone = try XCTUnwrap(ReadFixture.samOverTheBar().evidence())
        XCTAssertNil(alone.talk.first?.others)
    }

    // MARK: The memory

    func testWhatTheOwnerConfirmedAndRefusedAndTheEarlierReadGoIn() throws {
        let f = ReadFixture.samOverTheBar()
        var profile = CoachProfile()
        profile.facts = [CoachFact(kind: .context, text: "Sam Carter decides alone on spend.", date: ReadFixture.now, person: f.samID),
                         CoachFact(kind: .role, text: "Ana leads the second team.", date: ReadFixture.now, person: f.ana.id.rawValue)]
        var no = CoachQuestion(statement: "Sam agrees when Sam nods.", kind: .preference, evidence: "", callID: nil, at: nil, asked: ReadFixture.now)
        no.status = .rejected
        no.person = f.samID
        profile.questions = [no]
        profile.people["Sam Carter"] = CoachPerson(note: "", calls: 6, lastSeen: ReadFixture.now)
        profile.people["Sam Carter"]!.person = f.samID
        profile.people["Sam Carter"]!.brief = PersonBrief(headline: "Bring a clear recommendation.", sections: [], calls: 6, updated: ReadFixture.now, style: 2)
        var e = try XCTUnwrap(f.evidence(profile: profile))
        XCTAssertEqual(e.confirmed, ["P1 decides alone on spend."])
        XCTAssertEqual(e.notTrue, ["P1 agrees when P1 nods."])
        XCTAssertNil(e.earlier, "a read of the older style is no hypothesis: it would bring the two failures back")
        profile.people["Sam Carter"]!.brief = PersonBrief(headline: "Sam decides late.", sections: [
            PersonBrief.Section(title: "How Sam thinks", points: [PersonBrief.Point(text: "Sam asks for the earlier case first.", moments: [])]),
        ], calls: 6, updated: ReadFixture.now)
        profile.people["Ana Ruiz"] = CoachPerson(note: "", calls: 6, lastSeen: ReadFixture.now)
        profile.people["Ana Ruiz"]!.brief = PersonBrief(headline: "Ana decides in the room.", sections: [], calls: 6, updated: ReadFixture.now)
        profile.people["Avery Webb"] = CoachPerson(note: "", calls: 0, lastSeen: ReadFixture.now)
        profile.people["Avery Webb"]!.brief = PersonBrief(headline: "Avery likes detail.", sections: [], calls: 9, updated: ReadFixture.now, style: 2)
        e = try XCTUnwrap(f.evidence(profile: profile))
        XCTAssertEqual(e.earlier, "- P1 decides late.\n- P1 asks for the earlier case first.", "the person's own read only")
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertTrue(text.contains("## What the Owner confirmed about P1 (true: build on it)\n- P1 decides alone on spend."))
        XCTAssertTrue(text.contains("## What the Owner said is not true or not right"))
        XCTAssertTrue(text.contains("## The earlier read (hypotheses only"))
        XCTAssertFalse(text.contains("decides in the room"), "another person's read is no part of this pack")
    }
}
