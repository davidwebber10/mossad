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

        // Six dials, five with a dot and the owner's ring; pace is not known.
        XCTAssertEqual(p.dials.map(\.id), ["order", "detail", "decision", "risk", "objection", "pace"])
        XCTAssertEqual(p.knownDials.map(\.id), ["order", "detail", "decision", "risk", "objection"])
        let order = try XCTUnwrap(p.dials.first)
        XCTAssertEqual(order.leans, .left)
        XCTAssertEqual(order.traitID, "id-sam|order|answer_first|any")
        XCTAssertNotNil(order.owner, "the owner's ring, from the owner's own habits")
        XCTAssertGreaterThan(try XCTUnwrap(order.owner), try XCTUnwrap(order.person))
        XCTAssertNil(p.dials.last?.person)

        // "You and Sam": the differences first, then nothing made up.
        XCTAssertEqual(p.pairs.count, 3)
        XCTAssertTrue(p.pairs.allSatisfy { $0.kind == .differs })
        XCTAssertTrue(p.pairs.contains { $0.text == "You open with the path. Sam asks for the answer first." }, "\(p.pairs.map(\.text))")

        // The talk of the 1:1s, each one's part of the two.
        let talk = try XCTUnwrap(p.talk)
        let share = try XCTUnwrap(talk.share)
        XCTAssertTrue(talk.shareOfOneOnOnes)
        XCTAssertEqual(talk.caption, "of the talk in your 1:1s")
        XCTAssertEqual(share.you + share.them, 1, accuracy: 0.0001)
        XCTAssertEqual(share.you, 0.34, accuracy: 0.01)
        XCTAssertEqual(talk.shareLine(first: p.first), "You 34% · Sam 66% of the talk in your 1:1s")
        let cutIns = try XCTUnwrap(talk.cutIns), questions = try XCTUnwrap(talk.questions)
        XCTAssertGreaterThan(cutIns.them, cutIns.you, "Sam cuts in on every second call, the owner on every fifth")
        XCTAssertGreaterThan(cutIns.you, 0)
        XCTAssertEqual(questions.you, 1, accuracy: 0.0001, "one question of the owner's in each call")
        XCTAssertEqual(questions.them, 1, accuracy: 0.0001)

        // The pulse, by the band's rule: the invite is a bar, and the older record of Sam is the day they first met.
        let pulse = try XCTUnwrap(p.pulse)
        XCTAssertEqual(pulse.weeks.count, 26)
        XCTAssertEqual(pulse.rhythm, "Each week")
        XCTAssertNotNil(pulse.stateWords)
        XCTAssertEqual(pulse.firstMet, world.record("m0").start)

        XCTAssertEqual(p.phrases.first?.text, "show me the number")
        XCTAssertEqual(p.phrases.first?.count, 22)
        XCTAssertTrue(p.phrases.contains { $0.text == "walk me through it" }, "\(p.phrases.map(\.text))")

        // Small talk: what stands, the newest first, also from the record Sam took in; one prompt has a day to come.
        XCTAssertEqual(p.smallTalk.map(\.text), ["Sam goes to Italy in January, two weeks in Puglia.", "Sam's daughter Mia started at the university this autumn.",
                                                  "Sam got a puppy, a beagle called Otto."])
        XCTAssertTrue(p.smallTalk.allSatisfy { $0.person == "id-sam" })
        XCTAssertEqual(p.askAbout.compactMap(SmallTalkRules.askWords), ["Ask about the trip to Italy", "Ask about how Mia likes the university"])

        // The read in the style of now, each point resolved for the page.
        let read = try XCTUnwrap(p.read)
        XCTAssertEqual(read.style, PersonBrief.currentStyle)
        XCTAssertEqual(read, world.samRead)
        XCTAssertNil(p.readNeeds)
        XCTAssertNil(p.readComing)
        XCTAssertEqual(p.readPoints.count, 4, "the headline and three points")
        let headline = try XCTUnwrap(p.headlineDetail)
        XCTAssertEqual(headline.id, PersonBrief.Point.id(of: read.headline))
        XCTAssertNil(headline.count)
        XCTAssertEqual(headline.proofs.map(\.words), ["Before we pick a carrier I need the number for each lane."])
        let insight = try XCTUnwrap(p.detail(of: read.sections[0].points[0]))
        XCTAssertEqual(insight.id, read.sections[0].points[0].id)
        XCTAssertEqual(insight.count, "in 6 of 30 calls")
        XCTAssertEqual(insight.moments, 3)
        XCTAssertEqual(insight.proofs.map(\.words), ["Before we pick a carrier I need the number for each lane.", "Okay, that I did not have, then yes."],
                       "a moment whose line is gone is left out")
        let proof = try XCTUnwrap(insight.proofs.first)
        XCTAssertEqual(proof.callID, "c2")
        XCTAssertEqual(proof.day, world.record("c2").start)
        XCTAssertEqual(proof.link?.absoluteString, "mossad://call/c2?t=\(Int(proof.at.rounded(.down)))")
        XCTAssertEqual(p.detail(of: read.sections[1].points[0])?.count, "in 3 of 30 calls")
    }

    func testThePageIsTheSameThroughItsFileForm() throws {
        let p = try XCTUnwrap(page("id-sam"))
        let data = try JSONEncoder.coach.encode(p)
        XCTAssertEqual(try JSONDecoder.coach.decode(PersonPageData.self, from: data), p, "a preview fills the page from a JSON file")
    }

    // MARK: The other people of the table

    func testAThinPersonHasThePulseTheNumbersAndTheNeedsMoreLine() throws {
        let p = try XCTUnwrap(page("id-ana"))
        XCTAssertEqual([p.name, p.first], ["Ruiz, Ana", "Ana"], "the given name, never the first word")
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
        XCTAssertNil(pulse.stateWords)
        XCTAssertEqual(try XCTUnwrap(p.talk?.share).you, 0.32 / 0.82, accuracy: 0.001)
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
        XCTAssertEqual(back.smallTalk.map(\.text), ["Dana's son Theo plays in the cup final on Saturday."])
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
        // The counts and the person's own words stay.
        XCTAssertEqual(off.pulse, on.pulse)
        XCTAssertEqual(off.talk, on.talk)
        XCTAssertEqual(off.phrases, on.phrases)
        XCTAssertEqual(off.smallTalk, on.smallTalk)
        XCTAssertEqual(off.askAbout, on.askAbout)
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

    func testAMeetingThatLeftGivesNothing() throws {
        let p = try XCTUnwrap(page("id-sam", leaving: ["c1", "c2", "m0"]))
        XCTAssertEqual(p.smallTalk.map(\.text), ["Sam's daughter Mia started at the university this autumn."], "a fact of a meeting that left does not stand")
        XCTAssertEqual(p.headlineDetail?.proofs, [])
        XCTAssertEqual(p.headlineDetail?.moments, 1, "the point still shows, with no proof")
        XCTAssertEqual(p.detail(of: try XCTUnwrap(p.read).sections[0].points[0])?.proofs.map(\.callID), ["c8"])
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
        XCTAssertEqual(p.talk?.questions, PersonPageData.Two(you: 1, them: 0))
        // No meeting they spoke in: nothing, never 0.
        XCTAssertNil(try XCTUnwrap(world.tools(records: []).personPage("id-ana", calendar: calendar)).talk)
        XCTAssertNil(try XCTUnwrap(world.tools(records: []).personPage("id-ana", calendar: calendar)).pulse)
        XCTAssertEqual(PersonPageData.Talk.number(0.4), "0.4")
        XCTAssertEqual(PersonPageData.Talk.number(11.2), "11")
        XCTAssertEqual(PersonPageData.Talk.number(0), "0")
    }
}
