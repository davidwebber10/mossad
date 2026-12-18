import XCTest
@testable import MossadCore

/// The phrases a person says much more often than the other people of the owner's meetings. Pure: made-up records.
final class SignaturePhrasesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let owner = "Avery Webb"

    private func person(_ name: String, owner: Bool = false) -> Person {
        Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: now)
    }

    private lazy var avery = person("Avery Webb", owner: true)
    private lazy var sam = person("Sam Carter")
    private lazy var ana = person("Ana Ruiz")
    private lazy var lee = person("Lee Park")
    private var saved: CoachPeople { CoachPeople(people: [avery, sam, ana, lee]) }
    private var samID: String { sam.id.rawValue }

    private static let keys = ["Avery Webb": "me:A", "Sam Carter": "them:A", "Ana Ruiz": "them:B", "Speaker C": "them:C", "Lee Park": "them:D"]
    static let neutral = "We went through the shipping lanes and the carrier schedule for the next quarter in some detail today"

    private func line(_ who: String, _ text: String, start: Double = 0, seconds: Double = 300) -> Utterance {
        let key = Self.keys[who]!.split(separator: ":")
        return Utterance(track: key[0] == "me" ? .me : .them, speakerLabel: String(key[1]), start: start, end: start + seconds, text: text)
    }

    /// One written meeting. Each line lasts `seconds`.
    private func call(_ id: String, daysAgo: Double = 10, seconds: Double = 300, tags: [String] = [], _ lines: [(String, String)]) -> CallRecord {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(3600), status: .written)
        r.tags = tags
        for (who, _) in lines { r.speakerNames[Self.keys[who]!] = who }
        r.utterances = lines.enumerated().map { i, l in line(l.0, l.1, start: Double(i) * seconds, seconds: seconds) }
        return r
    }

    /// Meetings where Sam says each of `sam` once as a sentence of its own, and the others talk about the same work.
    private func meetings(_ count: Int, sam phrases: [String], others: [String] = [], daysAgo: Double = 10, tags: [String] = []) -> [CallRecord] {
        (0..<count).map { i in
            var lines: [(String, String)] = [("Avery Webb", Self.neutral), ("Ana Ruiz", Self.neutral), ("Speaker C", Self.neutral)]
            for p in phrases { lines.append(("Sam Carter", "\(p).")) }
            lines.append(("Sam Carter", Self.neutral))
            for o in others { lines.append(("Ana Ruiz", "\(Self.neutral), \(o).")) }
            return call("c\(i)", daysAgo: daysAgo, tags: tags, lines)
        }
    }

    private func twice(_ phrases: String...) -> [String] { phrases.flatMap { [$0, $0] } }

    private func phrases(_ records: [CallRecord], names: Set<String> = []) -> [SignaturePhrase] {
        SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: names, now: now)[samID] ?? []
    }

    private func texts(_ records: [CallRecord], names: Set<String> = []) -> [String] { phrases(records, names: names).map(\.text) }

    // MARK: What counts

    func testAPhraseSaidOftenInManyMeetingsIsTheirs() throws {
        let found = phrases(meetings(4, sam: ["what\u{2019}s the ask", "What's the ask"]))
        XCTAssertEqual(found.map(\.text), ["what's the ask"])
        let ask = try XCTUnwrap(found.first)
        XCTAssertEqual(ask.count, 8)
        XCTAssertEqual(ask.meetings, 4)
        XCTAssertEqual(ask.id, "what's the ask")
        XCTAssertTrue(ask.ratio.isFinite, "Nobody else said it: the floor of one use keeps the ratio a number")
        // 8 uses in 96 words, against one use in the 216 words of the others.
        XCTAssertEqual(ask.ratio, (8.0 / 96) / (1.0 / 216), accuracy: 0.001)
    }

    func testFewerThanSixUsesIsNone() {
        XCTAssertEqual(texts(meetings(6, sam: ["what's the ask"])), ["what's the ask"])
        XCTAssertEqual(texts(meetings(5, sam: ["what's the ask"])), [])
    }

    func testFewerThanThreeMeetingsIsNone() {
        XCTAssertEqual(texts(meetings(2, sam: Array(repeating: "what's the ask", count: 5))), [])
        XCTAssertEqual(texts(meetings(3, sam: Array(repeating: "what's the ask", count: 5))), ["what's the ask"])
    }

    func testTheRateMustBeFourTimesTheRateOfTheOthers() {
        // Sam: 8 uses in 96 words. The others have 216 words and then 3 more for each use.
        func found(others uses: Int) -> [String] {
            var records = meetings(4, sam: twice("what's the ask"))
            for i in 0..<uses { records[i % 4].utterances.append(line("Ana Ruiz", "What's the ask?")) }
            return texts(records)
        }
        XCTAssertEqual(found(others: 4), ["what's the ask"], "8 in 96 against 4 in 228 is 4.75 times")
        XCTAssertEqual(found(others: 5), [], "8 in 96 against 5 in 231 is 3.85 times")
    }

    func testTheOwnerAndUnnamedSpeakersCountAsOthers() {
        var records = meetings(4, sam: twice("what's the ask"))
        for i in records.indices {
            for who in ["Avery Webb", "Speaker C"] { records[i].utterances.append(line(who, "What's the ask?")) }
        }
        XCTAssertEqual(texts(records), [])
    }

    func testAPhraseTheOthersOfTheSameMeetingsSayTooIsTheMeetingsTopic() {
        // 40 meetings without Sam make the rate of all others low, but in Sam's own meetings Ana says it more often.
        var records = meetings(4, sam: twice("the glaze batch"), others: Array(repeating: "the glaze batch", count: 3))
        XCTAssertEqual(texts(records), [])
        records += (0..<40).map { call("x\($0)", [("Avery Webb", Self.neutral), ("Ana Ruiz", Self.neutral), ("Speaker C", Self.neutral)]) }
        XCTAssertEqual(texts(records), [], "Four times the rate of everybody, but not of the people Sam talked with")
        let alone = meetings(4, sam: twice("the glaze batch")) + records.suffix(40)
        XCTAssertEqual(texts(alone), ["the glaze batch"])
    }

    // MARK: Which meetings

    func testOnlyWrittenMeetingsOfTheLastTwelveMonthsHere() {
        XCTAssertEqual(texts(meetings(4, sam: twice("what's the ask"), daysAgo: 300)), ["what's the ask"])
        XCTAssertEqual(texts(meetings(4, sam: twice("what's the ask"), daysAgo: 400)), [])
        let recorded = meetings(4, sam: twice("what's the ask")).map { var r = $0; r.status = .transcribed; return r }
        XCTAssertEqual(texts(recorded), [])
        let moving = meetings(4, sam: twice("what's the ask")).map { var r = $0; r.moveTo = "work"; return r }
        XCTAssertEqual(texts(moving), [])
    }

    func testAnOldMeetingCountsForNobody() {
        // The old meetings hold the phrase for everybody. They are out, so Sam's rate is still the higher.
        let old = meetings(8, sam: [], others: Array(repeating: "what's the ask", count: 6), daysAgo: 400)
        XCTAssertEqual(texts(meetings(4, sam: twice("what's the ask")) + old), ["what's the ask"])
    }

    func testANotesOnlyMeetingCountsWhenItHasLines() {
        let records = meetings(4, sam: twice("what's the ask")).map { var r = $0; r.source = "geminiNotes"; return r }
        XCTAssertEqual(texts(records), ["what's the ask"])
    }

    func testUnderTwentyMinutesOfTalkIsNone() {
        func found(seconds: Double) -> [String] {
            texts(meetings(4, sam: twice("what's the ask")).map { r -> CallRecord in
                var r = r
                r.utterances = r.utterances.map { var u = $0; u.end = u.start + seconds; return u }
                return r
            })
        }
        XCTAssertEqual(found(seconds: 99), [], "12 lines of 99 seconds are under 20 minutes")
        XCTAssertEqual(found(seconds: 100), ["what's the ask"])
    }

    // MARK: Whose line

    func testALineIsThePersonsByTheRecordsIDAndTheMergedPersonGetsIt() {
        var merged = person("Sam C")
        merged.mergedInto = sam.id
        let people = CoachPeople(people: [avery, sam, ana, lee, merged])
        let records = meetings(4, sam: twice("what's the ask")).map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "Someone"
            r.speakerPeople = ["them:A": merged.id.rawValue]
            return r
        }
        let out = SignaturePhrases.compute(records: records, saved: people, owner: owner, names: [], now: now)
        XCTAssertEqual(out[samID]?.map(\.text), ["what's the ask"])
        XCTAssertNil(out[merged.id.rawValue])
    }

    func testAnUnnamedVoiceAndAFirstNameAloneGetNoPhrases() {
        for label in ["Speaker A", "Sam", "Somebody Else"] {
            let records = meetings(4, sam: twice("what's the ask")).map { r -> CallRecord in
                var r = r
                r.speakerNames["them:A"] = label
                return r
            }
            XCTAssertTrue(SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now).isEmpty, label)
        }
    }

    func testTheOwnerHasNoneEvenByTheRecordsID() {
        let records = meetings(4, sam: twice("what's the ask")).map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "A. Webb"
            r.speakerPeople = ["them:A": avery.id.rawValue]
            return r
        }
        XCTAssertTrue(SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now).isEmpty)
    }

    func testAPersonWithKeepAReadOffHasNoneAndCountsWithTheOthers() {
        var quiet = sam
        quiet.doNotProfile = true
        let people = CoachPeople(people: [avery, quiet, ana, lee])
        var records = meetings(4, sam: twice("what's the ask"))
        XCTAssertTrue(SignaturePhrases.compute(records: records, saved: people, owner: owner, names: [], now: now).isEmpty)
        // Ana says it as often as Sam, who is one of the others now: it is not Ana's alone.
        for i in records.indices {
            records[i].utterances += [line("Ana Ruiz", "What's the ask?"), line("Ana Ruiz", "What's the ask?"), line("Ana Ruiz", Self.neutral)]
        }
        XCTAssertTrue(SignaturePhrases.compute(records: records, saved: people, owner: owner, names: [], now: now).isEmpty)
    }

    func testEachPersonGetsTheirOwnInOneCount() {
        var records = meetings(4, sam: twice("what's the ask"))
        for i in records.indices {
            records[i].utterances += [line("Ana Ruiz", "Long story short."), line("Ana Ruiz", "Long story short.")]
        }
        let out = SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now)
        XCTAssertEqual(out[samID]?.map(\.text), ["what's the ask"])
        XCTAssertEqual(out[ana.id.rawValue]?.map(\.text), ["long story short"])
        XCTAssertEqual(out.count, 2)
    }

    // MARK: One line, one sentence

    func testAPhraseNeverCrossesTwoLines() {
        let records = (0..<4).map { i in
            call("c\(i)", [("Ana Ruiz", Self.neutral),
                           ("Sam Carter", "\(Self.neutral) what's the"), ("Sam Carter", "ask \(Self.neutral)"),
                           ("Sam Carter", "\(Self.neutral) what's the"), ("Sam Carter", "ask \(Self.neutral)")])
        }
        XCTAssertEqual(texts(records), [])
    }

    func testAPhraseNeverCrossesACommaOrTheEndOfASentence() {
        XCTAssertEqual(texts(meetings(4, sam: twice("what's the, ask"))), [])
        XCTAssertEqual(texts(meetings(4, sam: twice("What's the. Ask"))), [])
    }

    func testAHyphenIsASpace() throws {
        let found = phrases(meetings(3, sam: ["a quick follow-up", "a quick follow up"]))
        XCTAssertEqual(found.map(\.text), ["a quick follow up"])
        XCTAssertEqual(found.first?.count, 6)
    }

    // MARK: What is left out

    func testFillersAndCommonWordsAreNoSignature() {
        let records = meetings(4, sam: twice("you know", "I mean", "kind of", "sort of", "um", "uh", "yeah", "okay", "you know what I mean",
                                             "so yeah", "I think", "and then", "it is"))
        XCTAssertEqual(texts(records), [], "No filler, and no piece of one")
    }

    func testNoPhraseHoldsAFiller() {
        let said = twice("um honestly", "yeah no for sure", "fair enough you know", "I think we wait", "okay cool", "kind of weird")
        XCTAssertEqual(texts(meetings(4, sam: said)).sorted(), ["cool", "fair enough", "honestly", "no for sure", "we wait", "weird"])
    }

    func testALongPhraseOfCommonWordsCounts() {
        XCTAssertEqual(texts(meetings(4, sam: twice("as it were", "if you will"))).sorted(), ["as it were", "if you will"])
    }

    func testASayingOfMoreThanFourWordsShowsOnce() {
        XCTAssertEqual(texts(meetings(4, sam: twice("at the end of the day"))), ["end of the day"])
    }

    func testAPieceThatEndsWhereAnotherWordMustFollowIsNoPhrase() {
        XCTAssertEqual(texts(meetings(4, sam: twice("double click on the", "what I'm trying to say"))).sorted(), ["double click on", "i'm trying to say"])
    }

    func testAStumbleIsNoPhrase() {
        XCTAssertEqual(texts(meetings(4, sam: twice("I I I", "the the", "we we should"))), [])
    }

    func testAShortSingleWordAndADigitAreLeftOut() {
        // "phase 2" is no phrase, and "phase" is a word Sam says.
        XCTAssertEqual(texts(meetings(4, sam: twice("wow", "phase 2", "at 3 again", "honestly"))).sorted(), ["honestly", "phase"])
    }

    func testNamesAndCompaniesAreLeftOut() {
        let records = meetings(4, sam: twice("Thanks so much Ana", "The Acme rollout", "Loop in Lee", "Ana's idea", "Carter here"))
        XCTAssertEqual(texts(records, names: ["Acme"]).sorted(), ["idea", "loop in", "rollout", "thanks so much"])
    }

    func testInATranscriptWithNoCapitalsANameWordIsAlwaysTheName() {
        let records = meetings(4, sam: twice("Thanks so much Ana", "The Acme rollout", "Loop in Lee", "Let's park that")).map { r -> CallRecord in
            var r = r
            r.utterances = r.utterances.map { var u = $0; u.text = u.text.lowercased(); return u }
            return r
        }
        XCTAssertEqual(texts(records, names: ["acme"]).sorted(), ["loop in", "rollout", "thanks so much"])
    }

    func testANameWordWithNoCapitalIsAWordWhereTheLinesSaySo() {
        // Lee Park is a saved person, and "park" is a word too: with a capital it is the name.
        var records = meetings(4, sam: twice("Let's park that"))
        records[0].utterances.append(line("Ana Ruiz", "I asked Lee Park about it and Park said no."))
        XCTAssertEqual(texts(records), ["let's park that"])
        // "Will" is no name word at all: everybody says it.
        let will = CoachPeople(people: [avery, sam, ana, person("Will Hunter")])
        let out = SignaturePhrases.compute(records: meetings(4, sam: twice("Will do boss")), saved: will, owner: owner, names: [], now: now)
        XCTAssertEqual(out[samID]?.map(\.text), ["will do boss"])
    }

    func testAWordWithACapitalInsideASentenceIsAName() {
        // Nobody saved these: the transcript's own capital says they are names.
        let records = meetings(4, sam: twice("I asked Priya again", "The Shopify thing", "Shopify is down", "Use the ERP report"))
        XCTAssertEqual(texts(records).sorted(), ["i asked", "report"])
    }

    func testAWordAtTheStartOfASentenceIsNoName() {
        XCTAssertEqual(texts(meetings(4, sam: twice("Gotcha", "Honestly"))).sorted(), ["gotcha", "honestly"])
    }

    func testTopicTagsAreLeftOut() {
        let tags = ["Freight lanes", "Budget", "ERP migration"]
        let said = twice("freight lanes", "the freight lanes plan", "budgets", "the migration", "migration", "honestly")
        XCTAssertEqual(texts(meetings(4, sam: said, tags: tags)), ["honestly"])
        let old = meetings(1, sam: [], daysAgo: 500, tags: tags)
        XCTAssertEqual(texts(meetings(4, sam: said) + old), ["honestly"], "A topic of an older meeting is still a topic")
        XCTAssertEqual(Set(texts(meetings(4, sam: said))), ["freight lanes", "the freight lanes plan", "budgets", "the migration", "migration", "honestly"])
    }

    func testAPieceOfATopicPhraseGoesWithIt() {
        // "for the kiln" is said only inside "for the kiln schedule", which holds a tag.
        let records = meetings(4, sam: twice("for the kiln schedule"), tags: ["Kiln schedule"])
        XCTAssertEqual(texts(records), [])
    }

    func testAHiddenNumberLabelIsNoPhrase() {
        let found = texts(meetings(4, sam: twice("[card number]", "[security code]", "[Social Security number]", "honestly")))
        XCTAssertEqual(found, ["honestly"])
    }

    func testAShortPhraseInsideALongerOneThatCountsAsOftenGoes() {
        // 8 of the 10 uses of "the ask" are inside "what's the ask": 80%.
        var more = meetings(4, sam: twice("what's the ask"))
        more[0].utterances += [line("Sam Carter", "The ask."), line("Sam Carter", "The ask.")]
        XCTAssertEqual(texts(more), ["what's the ask"])
        more[1].utterances += [line("Sam Carter", "The ask.")]
        XCTAssertEqual(texts(more).sorted(), ["the ask", "what's the ask"], "8 of 11 is under 80%: both are phrases")
    }

    // MARK: Order and size

    func testAtMostSixByTheRatioThenTheCount() {
        let words = ["honestly", "basically", "fundamentally", "realistically", "candidly", "frankly", "obviously", "absolutely"]
        var records = meetings(4, sam: words.flatMap { [$0, $0] } + ["frankly", "frankly"])
        // Ana says "absolutely" in other meetings: its ratio is the lowest. Nobody says the others: the count decides.
        records += (0..<3).map { call("x\($0)", [("Avery Webb", Self.neutral), ("Ana Ruiz", "Absolutely. Absolutely.")]) }
        let found = phrases(records)
        XCTAssertEqual(found.count, 6)
        XCTAssertEqual(found.first?.text, "frankly", "The same floor of one use: the larger count first")
        XCTAssertEqual(found.map(\.text).dropFirst(), ["basically", "candidly", "fundamentally", "honestly", "obviously"])
        XCTAssertFalse(found.map(\.text).contains("absolutely"))
        XCTAssertEqual(found.map(\.count), [16, 8, 8, 8, 8, 8])
    }

    func testTheWeightByRank() {
        XCTAssertEqual((0..<6).map(SignaturePhrases.weight(rank:)), [1, 2, 2, 3, 3, 3])
    }

    // MARK: A whole person

    /// A made-up half year: Sam has habits, a job, and colleagues, and everybody has the fillers of a call.
    func testAPersonsHabitsShowAndTheirTopicsNamesAndFillersDoNot() {
        let talk = ["We went through the carrier schedule for the next quarter", "The warehouse count is done and the numbers look right",
                    "I can send the report after lunch if that helps", "There is still a gap in the forecast for the spring",
                    "The customer wants the samples before the trade show", "That order shipped late because the dock was full",
                    "Let me share my screen so we can look at it", "The new hire starts in two weeks and needs a laptop",
                    "We should move the review to the afternoon", "I do not have the numbers in front of me right now",
                    "The supplier raised the price again this month", "Nobody has looked at the returns since the summer"]
        let fillers = "You know, I mean, it is kind of a lot, so yeah."
        var seed: UInt64 = 7
        func next() -> String { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return talk[Int(seed >> 33) % talk.count] }
        let records = (0..<24).map { i -> CallRecord in
            var lines: [(String, String)] = []
            for who in ["Avery Webb", "Ana Ruiz", "Lee Park", "Speaker C"] {
                lines += [(who, "\(next()). \(next())."), (who, fillers), (who, "The kiln schedule is tight. \(next())."),
                          (who, "I asked Priya about the Shopify export.")]
            }
            if i % 6 == 0 { lines.append(("Ana Ruiz", "At the end of the day, \(next().lowercased()).")) }
            if i % 8 == 0 { lines.append(("Avery Webb", "Does that make sense?")) }
            lines += [("Sam Carter", "\(next()). At the end of the day, \(next().lowercased())."),
                      ("Sam Carter", "Honestly, \(next().lowercased()). What's the ask?"),
                      ("Sam Carter", fillers),
                      ("Sam Carter", "\(next()) for the kiln schedule. Does that make sense?"),
                      ("Sam Carter", "I asked Priya and Ana about the Shopify export, and \(next().lowercased())."),
                      ("Sam Carter", "Long story short, \(next().lowercased()). Let's park that.")]
            if i % 2 == 0 { lines.append(("Sam Carter", "Honestly? \(next()). So, at the end of the day, \(next().lowercased()).")) }
            if i == 3 { lines.append(("Avery Webb", "I talked to Lee Park, and Park wants the samples.")) }
            return call("m\(i)", daysAgo: Double(i * 7), seconds: 60, tags: ["Kiln schedule", "Forecast"], lines)
        }
        let found = phrases(records, names: ["Shopify"])
        XCTAssertEqual(Set(found.map(\.text)), ["end of the day", "what's the ask", "honestly", "does that make sense", "long story short", "let's park that"],
                       "\(found.map { "\($0.text) \($0.count)" })")
        XCTAssertEqual(found.first { $0.text == "honestly" }?.count, 36)
        XCTAssertEqual(found.first { $0.text == "end of the day" }?.meetings, 24)
    }

    // MARK: Speed

    /// Made-up talk: 10,000 words of two syllables, a few of them said most of the time, as in real speech.
    private func madeUp(meetings: Int, lines: Int, words: Int) -> [CallRecord] {
        let starts = Array("bcdfghjklmnprstvwz"), vowels = Array("aeiou")
        let syllables = starts.flatMap { c in vowels.map { "\(c)\($0)" } }
        let vocabulary = (0..<10_000).map { syllables[$0 / 100 % syllables.count] + syllables[$0 % 100 % syllables.count] + ($0 >= 9_000 ? "n" : "") }
        var seed: UInt64 = 42
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        func word() -> String {
            let u = Double(next() % 100_000) / 100_000
            return vocabulary[Int(u * u * u * u * Double(vocabulary.count))]
        }
        let speakers = ["Avery Webb", "Sam Carter", "Ana Ruiz", "Speaker C", "Lee Park"]
        return (0..<meetings).map { i in
            call("p\(i)", daysAgo: Double(i % 300), seconds: 30, (0..<lines).map { _ in
                (speakers[next() % speakers.count], (0..<words).map { _ in word() }.joined(separator: " "))
            })
        }
    }

    func testTwoHundredMeetingsAndFortyThousandWordsAreQuick() {
        let records = madeUp(meetings: 200, lines: 20, words: 10)
        XCTAssertEqual(records.reduce(0) { $0 + $1.utterances.reduce(0) { $0 + $1.text.split(separator: " ").count } }, 40_000)
        let began = Date()
        _ = SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now)
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
    }

    func testAYearOfLongMeetingsIsStillQuick() {
        // 300 meetings of 2,000 words: 600,000 words, in a build with no optimization.
        let records = madeUp(meetings: 300, lines: 100, words: 20)
        let began = Date()
        _ = SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now)
        let took = Date().timeIntervalSince(began)
        print("Signature phrases: 600,000 words in \(took) s")
        XCTAssertLessThan(took, 30)
    }
}
