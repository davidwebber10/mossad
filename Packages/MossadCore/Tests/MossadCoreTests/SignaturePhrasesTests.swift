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

    /// A meeting with no Sam where four other voices say each word of the records once, each as a sentence of its
    /// own, and then talk on: every word is an ordinary word, and nobody says a phrase.
    private func wordBook(for records: [CallRecord]) -> CallRecord {
        let words = Set(records.flatMap { $0.utterances.flatMap { SignatureText.plainWords($0.text) } }).sorted()
        let text = words.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }.joined(separator: " ")
        return call("book", ["Avery Webb", "Ana Ruiz", "Lee Park", "Speaker C"].map { ($0, text) } + (0..<30).map { _ in ("Speaker C", Self.neutral) })
    }

    /// The same words from some other people, in a meeting with no Sam.
    private func others(say text: String, _ who: [String] = ["Avery Webb", "Ana Ruiz", "Lee Park"], daysAgo: Double = 10) -> CallRecord {
        call("o\(who.count)-\(text.count)", daysAgo: daysAgo, who.map { ($0, text) })
    }

    /// `known`: the words of the records are ordinary words, said by other people too.
    private func all(_ records: [CallRecord], people: CoachPeople? = nil, names: Set<String> = [], known: Bool = true) -> [String: [SignaturePhrase]] {
        SignaturePhrases.compute(records: records + (known ? [wordBook(for: records)] : []), saved: people ?? saved, owner: owner, names: names, now: now)
    }

    private func phrases(_ records: [CallRecord], names: Set<String> = [], known: Bool = true) -> [SignaturePhrase] {
        all(records, names: names, known: known)[samID] ?? []
    }

    private func texts(_ records: [CallRecord], names: Set<String> = [], known: Bool = true) -> [String] {
        phrases(records, names: names, known: known).map(\.text)
    }

    // MARK: What counts

    func testAPhraseSaidOftenInManyMeetingsIsTheirs() throws {
        let found = phrases(meetings(4, sam: ["what\u{2019}s the ask", "What's the ask"]))
        XCTAssertEqual(found.map(\.text), ["what's the ask"])
        let ask = try XCTUnwrap(found.first)
        XCTAssertEqual(ask.count, 8)
        XCTAssertEqual(ask.meetings, 4)
        XCTAssertEqual(ask.id, "what's the ask")
        XCTAssertTrue(ask.ratio.isFinite, "Nobody else said it: the floor of one use keeps the ratio a number")
        XCTAssertEqual(ask.ratio, SignaturePhrases.ratioCap, "8 uses in 96 words against one use in the 216 words of the others is 18 times")
    }

    func testFewerThanSixUsesIsNone() {
        XCTAssertEqual(texts(meetings(6, sam: ["what's the ask"])), ["what's the ask"])
        XCTAssertEqual(texts(meetings(5, sam: ["what's the ask"])), [])
    }

    func testFewerThanThreeMeetingsIsNone() {
        XCTAssertEqual(texts(meetings(2, sam: Array(repeating: "what's the ask", count: 5))), [])
        XCTAssertEqual(texts(meetings(3, sam: Array(repeating: "what's the ask", count: 5))), ["what's the ask"])
    }

    func testTheRateMustBeFourTimesTheRateOfAllOthers() {
        // Sam: 8 uses in 96 words. Ana says it in meetings without Sam, 3 words each time.
        let base = meetings(4, sam: twice("what's the ask"))
        let book = wordBook(for: base)
        let rest = (base + [book]).reduce(0) { $0 + $1.utterances.filter { $0.speakerKey != "them:A" }.reduce(0) { $0 + SignatureText.plainWords($1.text).count } }
        var shown: Set<Bool> = []
        for uses in 1...40 {
            let away = (0..<uses).map { call("x\($0)", [("Ana Ruiz", "What's the ask?")]) }
            let found = texts(base + [book] + away, known: false)
            let ratio = (8.0 / 96) / (Double(uses) / Double(rest + 3 * uses))
            XCTAssertEqual(found == ["what's the ask"], ratio >= 4, "\(uses) uses: \(ratio) times")
            shown.insert(!found.isEmpty)
        }
        XCTAssertEqual(shown, [true, false])
    }

    func testTheRateMustBeFourTimesTheRateOfTheOthersOfTheSameMeetings() {
        // Sam: 8 uses in 96 words. The others of Sam's meetings have 216 words and then 3 more for each use.
        func found(others uses: Int) -> [SignaturePhrase] {
            var records = meetings(4, sam: twice("what's the ask"))
            for i in 0..<uses { records[i % 4].utterances.append(line("Ana Ruiz", "What's the ask?")) }
            return phrases(records)
        }
        XCTAssertEqual(found(others: 4).map(\.text), ["what's the ask"])
        XCTAssertEqual(found(others: 4).first?.ratio ?? 0, (8.0 / 96) / (4.0 / 228), accuracy: 0.001)
        XCTAssertEqual(found(others: 5).map(\.text), [], "8 in 96 against 5 in 231 is 3.85 times")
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
        let out = all(records, people: people)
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
            XCTAssertTrue(all(records).isEmpty, label)
        }
    }

    func testTheOwnerHasNoneEvenByTheRecordsID() {
        let records = meetings(4, sam: twice("what's the ask")).map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "A. Webb"
            r.speakerPeople = ["them:A": avery.id.rawValue]
            return r
        }
        XCTAssertTrue(all(records).isEmpty)
    }

    func testAPersonWithKeepAReadOffHasNoneAndCountsWithTheOthers() {
        var quiet = sam
        quiet.doNotProfile = true
        let people = CoachPeople(people: [avery, quiet, ana, lee])
        var records = meetings(4, sam: twice("what's the ask"))
        XCTAssertTrue(all(records, people: people).isEmpty)
        // Ana says it as often as Sam, who is one of the others now: it is not Ana's alone.
        for i in records.indices {
            records[i].utterances += [line("Ana Ruiz", "What's the ask?"), line("Ana Ruiz", "What's the ask?"), line("Ana Ruiz", Self.neutral)]
        }
        // "ask" is an ordinary word: the owner, Lee, and Sam say it.
        records.append(others(say: "Ask."))
        XCTAssertTrue(all(records, people: people, known: false).isEmpty)
        // With Sam's lines gone, it is Ana's.
        for i in 0..<4 { records[i].utterances.removeAll { $0.speakerKey == "them:A" } }
        records.append(others(say: "Ask.", ["Speaker C"]))
        XCTAssertEqual(all(records, people: people, known: false)[ana.id.rawValue]?.map(\.text), ["what's the ask"])
    }

    func testEachPersonGetsTheirOwnInOneCount() {
        var records = meetings(4, sam: twice("what's the ask"))
        for i in records.indices {
            records[i].utterances += [line("Ana Ruiz", "Long story short."), line("Ana Ruiz", "Long story short.")]
        }
        let out = all(records)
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
        records.append(others(say: "We can park here."))
        XCTAssertEqual(texts(records), ["let's park that"])
        // "Will" is no name word at all: everybody says it.
        let will = CoachPeople(people: [avery, sam, ana, person("Will Hunter")])
        let out = all(meetings(4, sam: twice("Will do boss")), people: will)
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

    func testAtMostSixByTheRatioThenTheCountThenTheText() {
        let words = ["honestly", "basically", "fundamentally", "realistically", "candidly", "frankly", "obviously", "absolutely"]
        var records = meetings(4, sam: words.flatMap { [$0, $0] } + ["frankly", "frankly"])
        // Ana says "absolutely" back 2 times: its ratio is under the cap. The others are at the cap: the count decides.
        records[0].utterances += [line("Ana Ruiz", "Absolutely."), line("Ana Ruiz", "Absolutely.")]
        let found = phrases(records)
        XCTAssertEqual(found.map(\.text), ["frankly", "basically", "candidly", "fundamentally", "honestly", "obviously"])
        XCTAssertEqual(found.map(\.count), [16, 8, 8, 8, 8, 8])
        XCTAssertEqual(found.map(\.ratio), Array(repeating: SignaturePhrases.ratioCap, count: 6))
    }

    func testTheOrderIsByTheRatioAgainstTheOthersOfTheSameMeetings() {
        var records = meetings(4, sam: twice("walk me through", "does that track", "fair enough"))
        // Sam: 8 uses of each in 136 words. In Sam's meetings Ana says one back 2 times and one 3 times: 228 words.
        records[0].utterances += [line("Ana Ruiz", "Does that track?"), line("Ana Ruiz", "Does that track?")]
        records[1].utterances += [line("Ana Ruiz", "Fair enough."), line("Ana Ruiz", "Fair enough."), line("Ana Ruiz", "Fair enough.")]
        // In other meetings Ana says the first one often: it does not change the order.
        records += (0..<6).map { call("x\($0)", [("Ana Ruiz", "Walk me through.")]) }
        let found = phrases(records)
        XCTAssertEqual(found.map(\.text), ["walk me through", "does that track", "fair enough"])
        XCTAssertEqual(found[0].ratio, SignaturePhrases.ratioCap)
        XCTAssertEqual(found[1].ratio, (8.0 / 136) / (2.0 / 228), accuracy: 0.001)
        XCTAssertEqual(found[2].ratio, (8.0 / 136) / (3.0 / 228), accuracy: 0.001)
    }

    func testPastTheCapTheCountDecidesSoARarePhraseIsNotAboveAHabit() {
        // "Honestly" 24 times, and Ana says it back 3 times. "Walk me through" 8 times, and nobody else says it.
        var records = meetings(4, sam: Array(repeating: "honestly", count: 6) + twice("walk me through"))
        for i in 0..<3 { records[i].utterances.append(line("Ana Ruiz", "Honestly.")) }
        let found = phrases(records)
        XCTAssertEqual(found.map(\.text), ["honestly", "walk me through"])
        XCTAssertEqual(found.map(\.count), [24, 8])
        XCTAssertEqual(found.map(\.ratio), [SignaturePhrases.ratioCap, SignaturePhrases.ratioCap])
    }

    // MARK: Ordinary words

    func testAPhraseWithAWordThatFewPeopleSayIsAJobWord() {
        let sam = meetings(4, sam: twice("die change", "at the end of the day", "walk me through"))
        // Three other people say "change", "end", and "walk". Nobody says "die".
        let ordinary = others(say: "We can change it. That is the end. I walk through it.")
        XCTAssertEqual(texts(sam + [ordinary], known: false).sorted(), ["end of the day", "walk me through"])
        XCTAssertEqual(texts(sam, known: false), [], "No word that others say: nothing is known to be ordinary")
        // "die" from two other people is still a word of a few people. From three it is a word of the meetings.
        let two = others(say: "The die is cast.", ["Avery Webb", "Ana Ruiz"])
        XCTAssertEqual(texts(sam + [ordinary, two], known: false).sorted(), ["end of the day", "walk me through"])
        let three = others(say: "The die is cast.")
        XCTAssertEqual(texts(sam + [ordinary, three], known: false).sorted(), ["die change", "end of the day", "walk me through"])
        // Only the meetings that are counted say which words are ordinary.
        let old = others(say: "The die is cast.", daysAgo: 400)
        XCTAssertEqual(texts(sam + [ordinary, old], known: false).sorted(), ["end of the day", "walk me through"])
    }

    func testVoicesWithNoNameAreOneOtherSpeaker() {
        let sam = meetings(4, sam: twice("die change")) + [others(say: "We can change it.")]
        // The owner, and a voice with no name in two meetings: two other speakers, as far as the records say.
        let unnamed = [call("u1", [("Avery Webb", "The die is cast."), ("Speaker C", "The die is cast.")]), call("u2", [("Speaker C", "The die is cast.")])]
        XCTAssertEqual(texts(sam + unnamed, known: false), [])
        XCTAssertEqual(texts(sam + unnamed + [call("u3", [("Ana Ruiz", "The die is cast.")])], known: false), ["die change"])
    }

    func testACoinedWordThatThePersonAloneSaysIsLeftOut() {
        // The cost of the rule: a word of Sam's own making is no ordinary word, so Sam's own saying with it is lost.
        let sam = meetings(4, sam: twice("net-net", "that is skookum", "honestly"))
        XCTAssertEqual(texts(sam + [others(say: "Honestly.")], known: false), ["honestly"])
        XCTAssertEqual(texts(sam + [others(say: "Honestly, skookum.")], known: false).sorted(), ["honestly", "that is skookum"])
        // "net-net" is also a word said two times in a row, so it stays out when others say "net".
        XCTAssertEqual(texts(sam + [others(say: "Honestly, net.")], known: false), ["honestly"])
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
                    "We should move the review to the afternoon", "I can park the truck behind the dock for now",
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
