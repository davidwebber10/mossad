import XCTest
@testable import MossadCore

/// The one maker of the person page: a table of made-up people against each field. Real records and files; no
/// model and no network.
final class PersonPageDataTests: XCTestCase {
    private var world: PersonPageWorld!
    private let now = PersonPageWorld.now
    private let calendar = PersonPageWorld.calendar

    override func setUpWithError() throws {
        world = try PersonPageWorld(root: tempDirectory())
    }

    private func page(_ id: String, personas: Bool = true, smallTalk: Bool = true, leaving: Set<String>? = nil, people: [Person]? = nil) -> PersonPageData? {
        world.tools(personas: personas, smallTalk: smallTalk, leaving: leaving, people: people).personPage(id, calendar: calendar)
    }

    // MARK: The full person

    func testAFullPersonHasEveryPart() throws {
        let p = try XCTUnwrap(page("id-sam"))
        XCTAssertEqual([p.person, p.name, p.first], ["id-sam", "Sam Carter", "Sam"])
        XCTAssertEqual([p.isOwner, p.sharedName, p.showsRead, p.oneOnOne], [false, false, true, true])

        // The archetype with the habits behind it and their calls.
        XCTAssertEqual(p.archetype?.name, "The Auditor")
        XCTAssertEqual(p.archetype?.superpower, "Finds the weak number in a plan before it costs money.")
        XCTAssertEqual(p.archetypeChips, [PersonPageData.Chip(id: "id-sam|evidence|numbers|any", words: "Needs numbers", calls: 9),
                                          PersonPageData.Chip(id: "id-sam|risk|downside_first|any", words: "Downside first", calls: 6),
                                          PersonPageData.Chip(id: "id-sam|decision|asks_for_time|any", words: "Asks for time", calls: 6)])
        XCTAssertEqual(p.archetypeChips.first?.callsText, "9 calls")
        XCTAssertEqual(p.archetypeCalls, 9)

        // Six dials, five with a dot; the owner's ring where the owner's own habit is known; pace is not known.
        XCTAssertEqual(p.dials.map(\.id), ["order", "detail", "decision", "risk", "objection", "pace"])
        XCTAssertEqual(p.knownDials.map(\.id), ["order", "detail", "decision", "risk", "objection"])
        let order = try XCTUnwrap(p.dials.first)
        XCTAssertEqual(order.leans, .left)
        XCTAssertEqual(order.traitID, "id-sam|order|answer_first|any")
        XCTAssertNotNil(order.owner, "the owner's ring, from the owner's own habits")
        XCTAssertGreaterThan(try XCTUnwrap(order.owner), try XCTUnwrap(order.person))
        XCTAssertNil(p.dials.last?.person)
        XCTAssertEqual(p.dials.map { $0.owner != nil }, [true, false, true, false, true, false])

        // "You and Sam": the differences first, then what matches, and nothing for a habit only one of the two has.
        XCTAssertEqual(p.pairs.map(\.kind), [.differs, .differs, .matches])
        XCTAssertEqual(p.pairs.map(\.text), ["You open with the path. Sam asks for the answer first.", "You decide in the room. Sam asks for time to decide.",
                                             "You both say no plainly."])

        // The talk of the 1:1s, each one's part of the two.
        let talk = try XCTUnwrap(p.talk)
        let share = try XCTUnwrap(talk.share)
        XCTAssertTrue(talk.shareOfOneOnOnes)
        XCTAssertEqual(talk.caption, "of the talk in your 1:1s")
        XCTAssertEqual(share.you + share.them, 1, accuracy: 0.0001)
        XCTAssertEqual(share.you, 0.34, accuracy: 0.01)
        XCTAssertEqual(talk.shareLine(first: p.first), "You 34% · Sam 66% of the talk in your 1:1s")
        let cutIns = try XCTUnwrap(talk.cutIns), questions = try XCTUnwrap(talk.questions)
        XCTAssertEqual(cutIns.you, 1.875, accuracy: 0.0001, "the owner cuts in once or twice in each call")
        XCTAssertEqual(cutIns.them, 3.75, accuracy: 0.0001, "and Sam two or three times")
        XCTAssertEqual(questions.you, 1, accuracy: 0.0001, "one question of the owner's in each call")
        XCTAssertEqual(questions.them, 2.8125, accuracy: 0.0001)
        XCTAssertEqual([PersonPageData.Talk.number(cutIns.you), PersonPageData.Talk.number(questions.them)], ["2", "3"])

        // The pulse, by the band's rule: the invite is a bar, and the older record of Sam is the day they first met.
        let pulse = try XCTUnwrap(p.pulse)
        XCTAssertEqual(pulse.weeks.count, 26)
        XCTAssertEqual(pulse.rhythm, "Each week")
        XCTAssertEqual(pulse.stateWords, "In rhythm · 11 weeks in a row")
        XCTAssertEqual(pulse.firstMet, world.record("m0").start)
        // The weeks of the fixture, and the meeting Sam was only invited to in its week.
        var weeks = PersonPageWorld.weeks
        weeks[19] += 1
        XCTAssertEqual(pulse.weeks, weeks)
        XCTAssertEqual(pulse.facts(calendar: calendar), [PersonPulse.Fact("Each week", "your usual rhythm"), PersonPulse.Fact("3 weeks", "longest gap, in July"),
                                                        PersonPulse.Fact("Jun 2026", "first met")])
        XCTAssertEqual(pulse.monthLabels(calendar: calendar).map(\.text), ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec", "Jan"])
        XCTAssertEqual(pulse.monthLabels(calendar: calendar).first?.index, 0)

        XCTAssertEqual(p.phrases.map(\.text), PersonPageDataTests.samPhrases)
        XCTAssertEqual(p.phrases.first?.count, 40)

        // Small talk: what stands, a day to come first, also from the record Sam took in.
        XCTAssertEqual(p.smallTalk.map(\.text), ["Sam's daughter plays in the cup final on Saturday.", "Sam goes to Italy in March, two weeks in Puglia.",
                                                  "Sam moved to a new house in October.", "Sam got a puppy, a beagle called Otto."])
        XCTAssertTrue(p.smallTalk.allSatisfy { $0.person == "id-sam" })
        XCTAssertEqual(p.askAbout.compactMap(SmallTalkRules.askWords), ["Ask about the cup final", "Ask about the trip to Italy"])

        // The read in the style of now, each point resolved for the page.
        let read = try XCTUnwrap(p.read)
        XCTAssertEqual(read.style, PersonBrief.currentStyle)
        XCTAssertEqual(read, world.samRead)
        XCTAssertNil(p.readNeeds)
        XCTAssertNil(p.readComing)
        XCTAssertEqual(p.readPoints.count, 10, "the headline and nine points")
        let headline = try XCTUnwrap(p.headlineDetail)
        XCTAssertEqual(headline.id, PersonBrief.Point.id(of: read.headline))
        XCTAssertNil(headline.count)
        XCTAssertEqual(headline.proofs.map(\.words), ["What does that compare with?"])
        let insight = try XCTUnwrap(p.detail(of: read.sections[0].points[0]))
        XCTAssertEqual(insight.id, read.sections[0].points[0].id)
        XCTAssertEqual(insight.count, "in 9 of 30 calls")
        XCTAssertEqual(insight.moments, 3)
        XCTAssertEqual(insight.proofs.map(\.words), ["What does that compare with?", "Against which quarter?", "So what was it before?"])
        let proof = try XCTUnwrap(insight.proofs.first)
        XCTAssertEqual(proof.callID, "c1")
        XCTAssertEqual(proof.day, world.record("c1").start)
        XCTAssertEqual(proof.link?.absoluteString, "mossad://call/c1?t=\(Int(proof.at.rounded(.down)))")
        let changed = try XCTUnwrap(p.detail(of: read.sections[0].points[2]))
        XCTAssertEqual(changed.moments, 3)
        XCTAssertEqual(changed.proofs.map(\.words), ["Okay, that I did not have. Then yes.", "You said that already."], "a moment whose line is gone is left out")
        XCTAssertEqual(p.detail(of: read.sections[1].points[0])?.count, "in 7 of 30 calls")
    }

    static let samPhrases = ["end of the day", "what's the ask", "show me the delta", "walk me through it", "fair enough", "long story short"]

    func testThePageIsTheSameThroughItsFileForm() throws {
        let p = try XCTUnwrap(page("id-sam"))
        let data = try JSONEncoder.coach.encode(p)
        XCTAssertEqual(try JSONDecoder.coach.decode(PersonPageData.self, from: data), p, "a preview fills the page from a JSON file")
    }

    // MARK: The other people of the table

    func testAThinPersonHasThePulseTheNumbersAndTheNeedsMoreLine() throws {
        let p = try XCTUnwrap(page("id-ana"))
        XCTAssertEqual([p.name, p.first], ["Ana Ruiz", "Ana"])
        XCTAssertTrue(p.showsRead)
        XCTAssertNil(p.archetype)
        XCTAssertEqual(p.archetypeChips, [])
        XCTAssertNil(p.archetypeCalls)
        XCTAssertEqual(p.dials, [], "six tracks with no dot are no group")
        XCTAssertEqual(p.pairs, [])
        XCTAssertEqual(p.phrases, [])
        XCTAssertEqual(p.smallTalk, [])
        XCTAssertEqual(p.askAbout, [])
        XCTAssertNil(p.read, "a read of another person in the older style shows nowhere")
        XCTAssertEqual(p.readPoints, [:])
        XCTAssertEqual(p.readNeeds, "Mossad needs more calls with Ana for a read: 3 of 5")
        XCTAssertNil(p.readComing)
        let pulse = try XCTUnwrap(p.pulse)
        XCTAssertEqual(pulse.weeks.reduce(0, +), 3)
        XCTAssertNil(pulse.rhythm, "three meetings are no rhythm")
        XCTAssertNotNil(pulse.longestGap)
        XCTAssertEqual(pulse.facts(calendar: calendar), [PersonPulse.Fact("Dec 2026", "first met")], "with no rhythm, a week between two meetings is no gap")
        XCTAssertNil(pulse.stateWords)
        XCTAssertEqual(try XCTUnwrap(p.talk?.share).you, 0.32 / 0.82, accuracy: 0.001)
    }

    func testTheFirstNameIsTheGivenNameOfTheWrittenForm() throws {
        // The calendar wrote Ana as "Ruiz, Ana": the page says "Ana", never the first word.
        let written = world.people.map { q -> Person in
            var q = q
            if q.id.rawValue == "id-ana" { q.displayName = "Ruiz, Ana" }
            return q
        }
        let records = world.records.map { r -> CallRecord in
            var r = r
            for (key, name) in r.speakerNames where name == "Ana Ruiz" { r.speakerNames[key] = "Ruiz, Ana" }
            return r
        }
        let p = try XCTUnwrap(world.tools(records: records, people: written).personPage("id-ana", calendar: calendar))
        XCTAssertEqual([p.name, p.first], ["Ruiz, Ana", "Ana"])
        XCTAssertEqual(p.readNeeds, "Mossad needs more calls with Ana for a read: 3 of 5")
        XCTAssertEqual(p.talk?.shareLine(first: p.first), "You 39% · Ana 61% of the talk in your 1:1s")
    }

    func testOverTheBarWithNoReadYetSaysThatTheCoachIsReading() throws {
        let p = try XCTUnwrap(page("id-lou"))
        XCTAssertNil(p.read)
        XCTAssertNil(p.readNeeds)
        XCTAssertEqual(p.readComing, "The coach is reading your calls with Lou.")
        // Lou spoke only in groups: the split is of the meetings together, and says so.
        let talk = try XCTUnwrap(p.talk)
        XCTAssertFalse(talk.shareOfOneOnOnes)
        XCTAssertEqual(talk.caption, "of what you two said in your meetings together")
        XCTAssertFalse(p.oneOnOne)
    }

    func testTheOwnersOwnPageHasOnlyTheOwnersRead() throws {
        let p = try XCTUnwrap(page("id-owner"))
        XCTAssertTrue(p.isOwner)
        XCTAssertEqual(p.first, "Avery")
        XCTAssertNil(p.pulse)
        XCTAssertNil(p.archetype)
        XCTAssertEqual(p.archetypeChips, [])
        XCTAssertEqual(p.dials, [])
        XCTAssertEqual(p.pairs, [])
        XCTAssertNil(p.talk)
        XCTAssertEqual(p.phrases, [])
        XCTAssertEqual(p.smallTalk, [])
        XCTAssertEqual(p.askAbout, [])
        XCTAssertEqual(p.read?.headline, "Avery works best from a short written plan.")
        XCTAssertEqual(p.read?.style, PersonBrief.ownerStyle)
        XCTAssertNil(p.readNeeds)
        XCTAssertNil(p.readComing)
        XCTAssertNil(try XCTUnwrap(page("id-owner", personas: false)).read, "with the reads off, no read of anybody")
    }

    func testAPersonWhoKeepsNoReadHasOnlyThePulse() throws {
        let p = try XCTUnwrap(page("id-dana"))
        XCTAssertFalse(p.showsRead)
        XCTAssertEqual(try XCTUnwrap(p.pulse).weeks.reduce(0, +), 6)
        var bare = PersonPageData(person: "id-dana", name: "Dana Lee", first: "Dana")
        bare.pulse = p.pulse
        XCTAssertEqual(p, bare, "the files hold a persona, small talk, a read, and a phrase of Dana: none shows")
        // With the switch on again, each part comes back from the same files.
        let on = world.people.map { q -> Person in
            var q = q
            q.doNotProfile = false
            return q
        }
        let back = try XCTUnwrap(page("id-dana", people: on))
        XCTAssertEqual(back.smallTalk.map(\.text), ["Dana's son Theo runs his first race on Sunday."])
        XCTAssertEqual(back.phrases.map(\.text), ["circle back on that"])
        XCTAssertEqual(back.read?.headline, "Dana READ")
        XCTAssertNotNil(back.talk)
    }

    func testWithTheReadsOffForThePlaceTheCoachsPartsGoAndTheCountsStay() throws {
        let on = try XCTUnwrap(page("id-sam")), off = try XCTUnwrap(page("id-sam", personas: false))
        XCTAssertFalse(off.showsRead)
        XCTAssertNil(off.archetype)
        XCTAssertEqual(off.archetypeChips, [])
        XCTAssertNil(off.archetypeCalls)
        XCTAssertEqual(off.dials, [])
        XCTAssertEqual(off.pairs, [])
        XCTAssertNil(off.read)
        XCTAssertEqual(off.readPoints, [:])
        XCTAssertNil(off.readNeeds)
        XCTAssertNil(off.readComing)
        // Small talk is the coach's memory of the person too: it goes with the reads.
        XCTAssertFalse(on.smallTalk.isEmpty || on.askAbout.isEmpty)
        XCTAssertEqual(off.smallTalk, [])
        XCTAssertEqual(off.askAbout, [])
        // The counts and the person's phrases stay.
        XCTAssertEqual(off.pulse, on.pulse)
        XCTAssertEqual(off.talk, on.talk)
        XCTAssertEqual(off.phrases, on.phrases)
        // And the reads off never says "needs more" of a thin person.
        XCTAssertNil(try XCTUnwrap(page("id-ana", personas: false)).readNeeds)
    }

    func testTwoSavedPeopleOfOneNameHaveOnlyThePulse() throws {
        for id in ["id-lee1", "id-lee2"] {
            let p = try XCTUnwrap(page(id))
            XCTAssertTrue(p.sharedName)
            XCTAssertFalse(p.showsRead)
            var bare = PersonPageData(person: id, name: "Lee Park", first: "Lee", sharedName: true)
            bare.pulse = p.pulse
            XCTAssertEqual(p, bare)
            XCTAssertEqual(try XCTUnwrap(p.pulse).weeks.reduce(0, +), 3, "the meetings by the name count both")
        }
    }

    func testTheSameFilesGiveTheSamePageEachTime() throws {
        // The weights behind a dial are sums in no fixed order: the page must not change by that.
        let first = try XCTUnwrap(page("id-sam"))
        for _ in 0..<20 { XCTAssertEqual(page("id-sam"), first) }
    }

    func testAMergedPersonIsReadByTheOneWhoTookThemIn() throws {
        let old = try XCTUnwrap(page("id-samold"))
        XCTAssertEqual(old.person, "id-sam")
        XCTAssertEqual(old, try XCTUnwrap(page("id-sam")))
    }

    func testAnIdThatIsNoLivePersonGivesNothing() throws {
        XCTAssertNil(page("id-nobody"))
        XCTAssertNil(page("Sam Carter"), "an id, never a name")
        XCTAssertNil(page(""))
        let gone = world.people.map { q -> Person in
            var q = q
            if q.id.rawValue == "id-ana" { q.deleted = now }
            return q
        }
        XCTAssertNil(page("id-ana", people: gone))
    }

    // MARK: The switches and what is gone

    func testSmallTalkFollowsItsSwitchAndTheCallersWord() throws {
        XCTAssertEqual(try XCTUnwrap(page("id-sam", smallTalk: false)).smallTalk, [], "Remember small talk is off")
        XCTAssertEqual(try XCTUnwrap(page("id-sam", smallTalk: false)).askAbout, [])
        let none = try XCTUnwrap(world.tools().personPage("id-sam", smallTalk: false, calendar: calendar))
        XCTAssertEqual(none.smallTalk, [])
        XCTAssertEqual(none.askAbout, [])
        XCTAssertNotNil(none.read, "the rest of the page stays")
    }

    func testSmallTalkShowsOnlyWhereTheReadsShow() throws {
        // The reads of people off, or the coach off: the place shows no read, so it shows no small talk.
        for (coach, reads) in [(true, false), (false, true), (false, false)] {
            let shows = MCPServer.showsPersonas(coachEnabled: coach, personaEnabled: reads, personaInMCP: true)
            let p = try XCTUnwrap(page("id-sam", personas: shows))
            XCTAssertEqual(p.smallTalk, [], "coach \(coach), reads \(reads)")
            XCTAssertEqual(p.askAbout, [], "coach \(coach), reads \(reads)")
        }
        let on = try XCTUnwrap(page("id-sam", personas: MCPServer.showsPersonas(coachEnabled: true, personaEnabled: true, personaInMCP: true)))
        XCTAssertEqual(on.smallTalk.count, 4)
    }

    func testAMeetingThatLeftGivesNothing() throws {
        let p = try XCTUnwrap(page("id-sam", leaving: ["c1", "c5", "m0"]))
        XCTAssertEqual(p.smallTalk.map(\.text), ["Sam's daughter plays in the cup final on Saturday."], "a fact of a meeting that left does not stand")
        XCTAssertEqual(p.headlineDetail?.proofs, [])
        XCTAssertEqual(p.headlineDetail?.moments, 1, "the point still shows, with no proof")
        XCTAssertEqual(p.detail(of: try XCTUnwrap(p.read).sections[0].points[0])?.proofs.map(\.callID), ["c4", "c9"])
        XCTAssertEqual(p.pulse?.firstMet, world.record("c\(PersonPageWorld.weeks.reduce(0, +) - 1)").start)
    }

    func testThePhrasesOfTheCallerAreTakenAsTheyAre() throws {
        let kept = [SignaturePhrase(text: "net-net", count: 41, meetings: 12, ratio: 9)]
        XCTAssertEqual(try XCTUnwrap(world.tools().personPage("id-sam", phrases: kept, calendar: calendar)).phrases, kept)
        XCTAssertEqual(try XCTUnwrap(world.tools().personPage("id-dana", phrases: kept, calendar: calendar)).phrases, [], "never for a person who keeps no read")
    }

    func testTheReadIsOnlyRead() throws {
        // A small talk file that does not decode stays where it is: this reader moves nothing aside.
        let file = SmallTalkStore(paths: world.paths).url("id-sam")
        try Data("not json".utf8).write(to: file)
        let p = try XCTUnwrap(page("id-sam"))
        XCTAssertEqual(p.smallTalk.map(\.text), ["Sam got a puppy, a beagle called Otto."], "the file of the record Sam took in still reads")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "not json")
    }

    // MARK: The parts' own rules

    func testEveryFixedHabitHasItsChipWords() {
        for dimension in PersonaDimension.allCases {
            for value in dimension.values {
                let words = PersonaChipWords.words(dimension: dimension.rawValue, value: value)
                XCTAssertNotNil(PersonaChipWords.table[dimension]?[value], "\(dimension.rawValue) \(value) has no words of its own")
                XCTAssertLessThanOrEqual(words.split(separator: " ").count, 4, words)
                XCTAssertEqual(words.first?.isUppercase, true, words)
            }
        }
        XCTAssertEqual(PersonaChipWords.words(dimension: "free:meeting_habits", value: "camera_off"), "Camera off")
    }

    func testTheTalkNumbersAreNilWhereTheMeetingsCannotGiveThem() throws {
        // One meeting is an anecdote: no split, but its cut-ins and questions are counts.
        let one = world.records.filter { $0.id == "a0" }
        let p = try XCTUnwrap(world.tools(records: one).personPage("id-ana", calendar: calendar))
        XCTAssertNil(p.talk?.share)
        XCTAssertNil(p.talk?.caption)
        XCTAssertEqual(p.talk?.cutIns, PersonPageData.Two(you: 0, them: 0))
        XCTAssertEqual(p.talk?.questions, PersonPageData.Two(you: 1, them: 1))
        // No meeting they spoke in: nothing, never 0.
        XCTAssertNil(try XCTUnwrap(world.tools(records: []).personPage("id-ana", calendar: calendar)).talk)
        XCTAssertNil(try XCTUnwrap(world.tools(records: []).personPage("id-ana", calendar: calendar)).pulse)
        XCTAssertEqual(PersonPageData.Talk.number(0.4), "0.4")
        XCTAssertEqual(PersonPageData.Talk.number(11.2), "11")
        XCTAssertEqual(PersonPageData.Talk.number(0), "0")
    }
}
