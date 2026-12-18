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
        PersonReadEvidence.build(person: (person ?? sam).id.rawValue, context: context(), profile: profile, now: Self.now)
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
        XCTAssertNil(PersonReadEvidence.build(person: "nobody", context: c, profile: CoachProfile(), now: ReadFixture.now))
    }

    func testTheOwnerAndAPersonWhoKeepsNoReadGetNoPack() {
        var f = ReadFixture()
        f.lee = ReadFixture.person("Lee Park", doNotProfile: true)
        for i in 0..<6 { f.call("g\(i)", daysAgo: Double(i + 1), lines: [(ReadFixture.owner, ReadFixture.long), ("Lee Park", ReadFixture.long), ("Sam Carter", ReadFixture.long)]) }
        let c = f.context()
        XCTAssertEqual(c.people, [f.samID])
        XCTAssertNil(PersonReadEvidence.build(person: f.avery.id.rawValue, context: c, profile: CoachProfile(), now: ReadFixture.now))
        XCTAssertNil(PersonReadEvidence.build(person: f.lee.id.rawValue, context: c, profile: CoachProfile(), now: ReadFixture.now))
    }

    // MARK: The moments

    func testEachKeptMomentHasItsIdItsPointerItsCallAndTheLinesAroundIt() throws {
        let f = ReadFixture.samOverTheBar()
        let e = try XCTUnwrap(f.evidence())
        XCTAssertTrue(e.bar.isMet)
        XCTAssertEqual(e.moments.map(\.id), ["M1", "M2", "M3", "M4", "M5", "M6"])
        let first = e.moments[0]
        XCTAssertEqual(first.pointer.callID, "s5", "the oldest call first inside a habit")
        XCTAssertEqual(first.call.handle, "C1")
        XCTAssertEqual(first.call.day, Int((ReadFixture.now.timeIntervalSince1970 - 45 * 86_400) / 86_400))
        XCTAssertEqual(first.text, ReadFixture.long)
        XCTAssertEqual(first.before, PersonReadEvidence.Line(who: "Owner", text: "I propose that we go ahead with subject 5 next month."))
        XCTAssertEqual(first.after?.who, "Owner")
        XCTAssertEqual(first.habits, [PersonReadEvidence.Counted(dimension: "evidence", value: "earlier_case", strength: .clear)])
        XCTAssertEqual(first.role, .decides)
        XCTAssertEqual(e.table["M1"]?.pointer, first.pointer)
        XCTAssertEqual(Set(e.calls.map(\.seriesHandle)), ["S1", "S2"])
        XCTAssertEqual(e.seriesCount, 2)
        XCTAssertTrue(e.canStand)
        // The pointer finds the line again in the record: the page's proof.
        let record = try XCTUnwrap(f.records.first { $0.id == "s5" })
        XCTAssertEqual(first.pointer.utterance(in: record, person: f.samID, saved: f.saved)?.text, ReadFixture.long)
    }

    func testTheProviderSeesHandlesAndNoNameNoTitleNoSummary() throws {
        var f = ReadFixture()
        for i in 0..<6 {
            let r = f.call("s\(i)", daysAgo: Double(10 + i * 7), title: "Zephyr rollout", lines: [
                (ReadFixture.owner, "Sam, I propose that we go ahead with it, and Lee Park agrees."),
                ("Sam Carter", "Avery, " + ReadFixture.long + " Ask Ana Ruiz and Lee Park as well."),
                ("Ana Ruiz", "Sam Carter is right about that, Avery."),
                ("Sam Carter", "Yep."),
            ])
            f.keep(r)
        }
        var profile = CoachProfile()
        profile.facts = [CoachFact(kind: .relationship, text: "Sam reports to Avery Webb.", date: ReadFixture.now, person: f.samID)]
        let e = try XCTUnwrap(f.evidence(profile: profile))
        let text = PersonReadPrompt.writerUser(e) + PersonReadPrompt.writerSystem
        for word in ["Sam", "Carter", "Avery", "Webb", "Ana", "Ruiz", "Lee", "Park", "Zephyr", "rollout", "SUMMARY"] {
            XCTAssertFalse(text.contains(word), word)
        }
        XCTAssertTrue(text.contains("Other: P1 is right about that, Owner."))
        XCTAssertTrue(text.contains("P1: Owner, I would rather see"))
        XCTAssertTrue(text.contains("- P1 reports to Owner."))
        XCTAssertTrue(text.contains("M1 | C1 | "))
        XCTAssertTrue(text.contains("| S1 | group | P1 decides"))
        XCTAssertEqual(e.name, "Sam Carter", "the name stays in code")
    }

    func testOneHundredAndFiftyMomentsAtMostSpreadOverTheCalls() throws {
        var f = ReadFixture()
        for i in 0..<40 {
            let r = f.call("s\(i)", daysAgo: Double(i + 1), lines: [(ReadFixture.owner, "Shall we go ahead?")] + (0..<5).map { ("Sam Carter", ReadFixture.long + " Part \($0).") })
            for line in 1...5 { f.keep(r, line: line, "evidence", line.isMultiple(of: 2) ? "numbers" : "earlier_case", strength: line == 5 ? .clear : .weak) }
        }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.moments.count, PersonReadEvidence.maxMoments)
        let byCall = Dictionary(grouping: e.moments, by: \.call.id).mapValues(\.count)
        XCTAssertEqual(byCall.count, 40, "every call has moments")
        XCTAssertEqual(Set(byCall.values), [3, 4])
        XCTAssertTrue(byCall.keys.allSatisfy { id in e.moments.contains { $0.call.id == id && $0.habits.first?.strength == .clear } }, "the clear moment of a call first")
        XCTAssertEqual(Set(e.moments.map(\.id)).count, 150)
    }

    func testALineKeptForTwoHabitsIsOneMomentPrintedOnce() throws {
        var f = ReadFixture.samOverTheBar()
        for r in f.records.prefix(3) { f.keep(r, "decision", "asks_for_time") }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.moments.count, 6)
        XCTAssertEqual(e.habits.map(\.key), ["evidence|earlier_case", "decision|asks_for_time"])
        XCTAssertEqual(e.moments.filter { $0.habits.count == 2 }.count, 3)
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertEqual(text.components(separatedBy: "M4 | ").count, 2, "printed once")
        XCTAssertTrue(text.contains("### How they decide: asks for time"))
        XCTAssertTrue(text.contains("Also counted here: M4, M5, M6."))
    }

    func testAHabitTheOwnerRefusedIsNotInThePack() throws {
        var f = ReadFixture.samOverTheBar()
        for r in f.records { f.keep(r, line: 3, "pace", "short_turns") }
        let trait = PersonaTrait.id(person: f.samID, dimension: "pace", value: "short_turns", condition: nil)
        let card = CoachFinding(id: "s0|trait|\(trait)", callID: "s0", date: ReadFixture.now, kind: .trait, text: "Sam keeps turns short.", skill: "", person: f.samID, trait: trait)
        f.answers = [FindingAnswer(card, verdict: .never, date: ReadFixture.now)]
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.habits.map(\.key), ["evidence|earlier_case"])
        XCTAssertEqual(e.moments.count, 6)
        XCTAssertFalse(PersonReadPrompt.writerUser(e).contains("short turns"))
    }

    // MARK: The exchanges

    func testTheExchangesAreLongTurnsWithTwoLinesAroundFromTheLastTwelveMonths() throws {
        var f = ReadFixture()
        let reasoning = "No, because if we do that then the second team waits, and I think the cost of the wait is larger than "
            + "the cost of doing it twice, unless somebody can show me that it is not."
        for i in 0..<5 {
            f.call("s\(i)", daysAgo: Double(20 + i), lines: [
                (ReadFixture.owner, "Line one."), ("Ana Ruiz", "Line two."), (ReadFixture.owner, "Line three, should we do it now?"),
                ("Sam Carter", reasoning), ("Ana Ruiz", "Line five."), ("Sam Carter", "Hmm."), (ReadFixture.owner, "Line seven."),
                (ReadFixture.owner, "Line eight."), ("Sam Carter", ReadFixture.long), ("Ana Ruiz", "Line ten."),
            ])
        }
        f.usual("old", daysAgo: 400)
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.bar.calls, 6)
        XCTAssertEqual(e.exchanges.count, 5, "not the call of more than 12 months ago")
        let x = try XCTUnwrap(e.exchanges.first)
        XCTAssertEqual(x.lines.compactMap { $0 }.map(\.who), ["Other", "Owner", "P1", "Other", "P1", "Owner", "Owner", "P1", "Other"],
                       "two lines before the first long turn, not three")
        XCTAssertEqual(x.lines.count, 9, "the two windows meet: no gap")
        // Each line of the person in an exchange can be cited, the short answer too.
        XCTAssertEqual(x.lines.compactMap { $0?.moment }.count, 3)
        XCTAssertTrue(e.moments.isEmpty)
        XCTAssertEqual(e.lines.count, 15)
        XCTAssertEqual(e.table[e.lines[1].id]?.text, "Hmm.")
        XCTAssertEqual(e.lines[1].before?.text, "Line five.")
        XCTAssertTrue(e.canStand)
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertTrue(text.contains("P1 [M2]: Hmm."))
        XCTAssertTrue(text.contains("## The exchanges where P1 reasons"))
    }

    func testAKeptMomentInAnExchangeKeepsItsOneId() throws {
        let f = ReadFixture.samOverTheBar()
        let e = try XCTUnwrap(f.evidence())
        let inExchanges = e.exchanges.flatMap { $0.lines.compactMap { $0?.moment } }
        XCTAssertTrue(Set(e.moments.map(\.id)).isSubset(of: Set(inExchanges)), "the long line is both a kept moment and a turn")
        XCTAssertEqual(e.lines.count, 6, "only the short answers are new lines")
        XCTAssertEqual(Set((e.moments + e.lines).map(\.id)).count, 12)
        XCTAssertEqual(e.lines.map(\.id).first, "M7")
    }

    func testTheExchangesComeFromTheTenCallsWhereThePersonSpokeMostWithinTheirLimit() throws {
        var f = ReadFixture()
        for i in 0..<14 {
            let lines = (0..<(i < 4 ? 1 : 3)).flatMap { n in [(ReadFixture.owner, "Question \(n)?"), ("Sam Carter", ReadFixture.long + " Part \(n).")] }
            f.call("s\(i)", daysAgo: Double(i + 1), lines: lines)
        }
        let e = try XCTUnwrap(f.evidence())
        XCTAssertEqual(e.exchanges.count, PersonReadEvidence.exchangeCalls)
        XCTAssertFalse(e.exchanges.contains { ["s0", "s1", "s2", "s3"].contains($0.call.id) }, "the calls where Sam said least")
        // A pack of very long calls stops at its limit.
        var big = ReadFixture()
        for i in 0..<10 {
            big.call("b\(i)", daysAgo: Double(i + 1), lines: (0..<40).flatMap { n in [(ReadFixture.owner, String(repeating: "word ", count: 60) + "\(n)?"),
                                                                                   ("Sam Carter", ReadFixture.long + ReadFixture.long + " Part \(n).")] })
        }
        let large = try XCTUnwrap(big.evidence())
        let size = large.exchanges.flatMap { $0.lines.compactMap { $0?.text.count } }.reduce(0, +)
        XCTAssertLessThanOrEqual(size, PersonReadEvidence.exchangeCharacters)
        XCTAssertGreaterThan(size, 20_000)
        XCTAssertEqual(large.exchanges.count, 10, "the calls take turns")
    }

    func testReasoningAndAnAnswerToAQuestionRankATurnOverALongReport() {
        let report = String(repeating: "and then the next lane went out on time ", count: 12)
        let question = Utterance(track: .me, speakerLabel: "A", start: 0, end: 2, text: "Should we do it?")
        let plain = PersonReadEvidence.reasoning(report, after: nil, isOwn: false)
        let reasoned = PersonReadEvidence.reasoning("No, because the cost depends on the second team, and I think we should wait unless it changes.", after: question, isOwn: false)
        XCTAssertGreaterThan(reasoned, plain)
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
                      PersonReadPrompt.writerUser(e).components(separatedBy: "## The counted")[0])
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
        XCTAssertEqual(e.earlier, "- P1 asks for the earlier case first.")
        XCTAssertEqual(e.otherReads, [["P1 decides in the room."]], "not the person's own read and not the owner's")
        let text = PersonReadPrompt.writerUser(e)
        XCTAssertTrue(text.contains("## What the Owner said is not true or not right"))
        XCTAssertTrue(text.contains("## The earlier read (hypotheses only"))
    }
}
