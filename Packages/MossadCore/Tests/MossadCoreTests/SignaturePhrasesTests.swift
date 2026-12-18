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

    /// One written meeting. Each line lasts `seconds`.
    private func call(_ id: String, daysAgo: Double = 10, seconds: Double = 300, tags: [String] = [], _ lines: [(String, String)]) -> CallRecord {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        var r = CallRecord(id: id, platform: .zoom, bundleID: "", start: start, end: start.addingTimeInterval(3600), status: .written)
        r.tags = tags
        for (who, _) in lines { r.speakerNames[Self.keys[who]!] = who }
        r.utterances = lines.enumerated().map { i, l in
            let key = Self.keys[l.0]!.split(separator: ":")
            return Utterance(track: key[0] == "me" ? .me : .them, speakerLabel: String(key[1]), start: Double(i) * seconds,
                             end: Double(i) * seconds + seconds, text: l.1)
        }
        return r
    }

    /// Meetings where Sam says each of `sam` once a line, and the others talk about the same work.
    private func meetings(_ count: Int, sam phrases: [String], others: [String] = [], daysAgo: Double = 10, tags: [String] = []) -> [CallRecord] {
        (0..<count).map { i in
            var lines: [(String, String)] = [("Avery Webb", Self.neutral), ("Ana Ruiz", Self.neutral), ("Speaker C", Self.neutral)]
            for p in phrases { lines.append(("Sam Carter", "\(p).")) }
            lines.append(("Sam Carter", Self.neutral))
            for o in others { lines.append(("Ana Ruiz", "\(Self.neutral), \(o).")) }
            return call("c\(i)", daysAgo: daysAgo, tags: tags, lines)
        }
    }

    private func phrases(_ records: [CallRecord], names: Set<String> = []) -> [SignaturePhrase] {
        SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: names, now: now)[samID] ?? []
    }

    private func texts(_ records: [CallRecord], names: Set<String> = []) -> [String] { phrases(records, names: names).map(\.text) }

    // MARK: What counts

    func testAPhraseSaidOftenInManyMeetingsIsTheirs() throws {
        let found = phrases(meetings(4, sam: ["what\u{2019}s the ask", "what's the ask"]))
        let ask = try XCTUnwrap(found.first { $0.text == "what's the ask" })
        XCTAssertEqual(ask.count, 8)
        XCTAssertEqual(ask.meetings, 4)
        XCTAssertEqual(ask.id, "what's the ask")
        XCTAssertTrue(ask.ratio.isFinite, "Nobody else said it: the floor of one use keeps the ratio a number")
        XCTAssertGreaterThanOrEqual(ask.ratio, 4)
    }

    func testFewerThanSixUsesIsNone() {
        XCTAssertTrue(texts(meetings(6, sam: ["what's the ask"])).contains("what's the ask"))
        XCTAssertFalse(texts(meetings(5, sam: ["what's the ask"])).contains("what's the ask"))
    }

    func testFewerThanThreeMeetingsIsNone() {
        XCTAssertFalse(texts(meetings(2, sam: Array(repeating: "what's the ask", count: 5))).contains("what's the ask"))
    }

    func testAPhraseOthersSayAboutAsOftenIsNone() {
        let records = meetings(4, sam: ["what's the ask", "what's the ask"], others: Array(repeating: "what's the ask", count: 4))
        XCTAssertFalse(texts(records).contains("what's the ask"))
    }

    func testTheOwnerAndUnnamedSpeakersCountAsOthers() {
        var records = meetings(4, sam: ["what's the ask", "what's the ask"])
        for i in records.indices {
            for who in ["Avery Webb", "Speaker C"] {
                let key = Self.keys[who]!.split(separator: ":")
                for _ in 0..<2 {
                    records[i].utterances.append(Utterance(track: key[0] == "me" ? .me : .them, speakerLabel: String(key[1]), start: 0, end: 1,
                                                           text: "\(Self.neutral), what's the ask."))
                }
            }
        }
        XCTAssertFalse(texts(records).contains("what's the ask"))
    }

    // MARK: Which meetings

    func testOnlyWrittenMeetingsOfTheLastTwelveMonthsHere() {
        XCTAssertTrue(texts(meetings(4, sam: ["what's the ask", "what's the ask"], daysAgo: 300)).contains("what's the ask"))
        XCTAssertTrue(texts(meetings(4, sam: ["what's the ask", "what's the ask"], daysAgo: 400)).isEmpty)
        let recorded = meetings(4, sam: ["what's the ask", "what's the ask"]).map { var r = $0; r.status = .transcribed; return r }
        XCTAssertTrue(texts(recorded).isEmpty)
        let moving = meetings(4, sam: ["what's the ask", "what's the ask"]).map { var r = $0; r.moveTo = "work"; return r }
        XCTAssertTrue(texts(moving).isEmpty)
    }

    func testANotesOnlyMeetingCountsWhenItHasLines() {
        let records = meetings(4, sam: ["what's the ask", "what's the ask"]).map { var r = $0; r.source = "geminiNotes"; return r }
        XCTAssertTrue(texts(records).contains("what's the ask"))
    }

    func testUnderTwentyMinutesOfTalkIsNone() {
        let records = meetings(4, sam: ["what's the ask", "what's the ask"]).map { r -> CallRecord in
            var r = r
            r.utterances = r.utterances.map { var u = $0; u.end = u.start + 60; return u }
            return r
        }
        XCTAssertTrue(texts(records).isEmpty)
    }

    // MARK: Whose line

    func testALineIsThePersonsByTheRecordsIDAndTheMergedPersonGetsIt() {
        var merged = person("Sam C")
        merged.mergedInto = sam.id
        let people = CoachPeople(people: [avery, sam, ana, lee, merged])
        let records = meetings(4, sam: ["what's the ask", "what's the ask"]).map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "Someone"
            r.speakerPeople = ["them:A": merged.id.rawValue]
            return r
        }
        let out = SignaturePhrases.compute(records: records, saved: people, owner: owner, names: [], now: now)
        XCTAssertTrue(out[samID]?.contains { $0.text == "what's the ask" } == true)
        XCTAssertNil(out[merged.id.rawValue])
    }

    func testAnUnnamedVoiceGetsNoPhrases() {
        let records = meetings(4, sam: ["what's the ask", "what's the ask"]).map { r -> CallRecord in
            var r = r
            r.speakerNames["them:A"] = "Speaker A"
            return r
        }
        XCTAssertTrue(SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now).isEmpty)
    }

    func testAPhraseNeverCrossesTwoLines() {
        let records = (0..<4).map { i in
            call("c\(i)", [("Ana Ruiz", Self.neutral),
                           ("Sam Carter", "\(Self.neutral) what's the"), ("Sam Carter", "ask \(Self.neutral)"),
                           ("Sam Carter", "\(Self.neutral) what's the"), ("Sam Carter", "ask \(Self.neutral)")])
        }
        XCTAssertFalse(texts(records).contains("what's the ask"))
    }

    // MARK: What is left out

    func testFillersAndCommonWordsAreNoSignature() {
        let records = meetings(4, sam: ["you know", "you know", "i mean", "i mean", "kind of", "kind of", "um", "um",
                                        "you know what i mean", "you know what i mean"])
        let found = texts(records)
        for filler in ["you know", "i mean", "kind of", "um", "you know what i mean", "what i mean", "you know what"] {
            XCTAssertFalse(found.contains(filler), filler)
        }
    }

    func testALongPhraseOfCommonWordsCountsAndTheEndOfTheDayToo() {
        let found = texts(meetings(4, sam: ["as it were", "as it were", "at the end of the day", "at the end of the day"]))
        XCTAssertTrue(found.contains("as it were"))
        XCTAssertTrue(found.contains("end of the day"), "\(found)")
        XCTAssertFalse(found.contains("at the end of"), "Three windows of one saying show as one: \(found)")
        XCTAssertFalse(found.contains("the end of the"), "\(found)")
    }

    func testAShortSingleWordAndADigitAreLeftOut() {
        let found = texts(meetings(4, sam: ["wow", "wow", "phase 2", "phase 2", "honestly", "honestly"]))
        XCTAssertFalse(found.contains("wow"))
        XCTAssertFalse(found.contains { $0.contains("2") })
        XCTAssertTrue(found.contains("honestly"))
    }

    func testNamesCompaniesAndTopicTagsAreLeftOut() {
        let records = meetings(4, sam: ["thanks ana", "thanks ana", "the acme rollout", "the acme rollout", "freight lanes", "freight lanes",
                                        "loop in lee", "loop in lee"], tags: ["Freight lanes"])
        let found = texts(records, names: ["Acme"])
        XCTAssertFalse(found.contains { $0.contains("ana") }, "\(found)")
        XCTAssertFalse(found.contains { $0.contains("acme") }, "\(found)")
        XCTAssertFalse(found.contains("freight lanes"), "\(found)")
        XCTAssertFalse(found.contains { $0.contains("lee") }, "\(found)")
        XCTAssertTrue(found.contains("thanks"), "\(found)")
    }

    func testAHiddenNumberLabelIsNoPhrase() {
        let found = texts(meetings(4, sam: ["[card number]", "[card number]", "[security code]", "[security code]"]))
        XCTAssertFalse(found.contains { $0.contains("card") || $0.contains("security") || $0.contains("number") || $0.contains("code") }, "\(found)")
    }

    func testAShortPhraseInsideALongerOneThatCountsAsOftenGoes() {
        let found = texts(meetings(4, sam: ["what's the ask", "what's the ask"]))
        XCTAssertTrue(found.contains("what's the ask"))
        XCTAssertFalse(found.contains("the ask"))
        XCTAssertFalse(found.contains("what's the"))
    }

    func testAShortPhraseSaidMuchMoreOftenThanTheLongerOneStays() {
        let found = texts(meetings(4, sam: ["the bottom line", "the bottom line", "bottom line", "bottom line", "bottom line"]))
        XCTAssertTrue(found.contains("the bottom line"), "\(found)")
        XCTAssertTrue(found.contains("bottom line"), "\(found)")
    }

    // MARK: Order and size

    func testAtMostSixByTheRatioThenTheCount() {
        let words = ["honestly", "basically", "fundamentally", "realistically", "candidly", "frankly", "obviously", "absolutely"]
        var records = meetings(4, sam: words.flatMap { [$0, $0] } + ["frankly", "frankly"])
        // Ana says "obviously" too: its ratio falls under 4.
        for _ in 0..<4 { records[0].utterances.append(Utterance(track: .them, speakerLabel: "B", start: 0, end: 1, text: "obviously")) }
        let found = phrases(records)
        XCTAssertEqual(found.count, 6)
        XCTAssertEqual(found.first?.text, "frankly", "The same ratio floor: the larger count first")
        XCTAssertFalse(found.map(\.text).contains("obviously"))
        XCTAssertEqual(found, found.sorted { ($0.ratio, $0.count) > ($1.ratio, $1.count) })
    }

    func testTheWeightByRank() {
        XCTAssertEqual((0..<6).map(SignaturePhrases.weight(rank:)), [1, 2, 2, 3, 3, 3])
    }

    // MARK: Speed

    func testTwoHundredMeetingsAndFortyThousandWordsAreQuick() {
        let vocabulary = ["shipping", "carrier", "schedule", "quarter", "budget", "review", "plan", "the", "and", "we", "will", "next",
                          "team", "launch", "customer", "price", "margin", "what's", "ask", "honestly", "pallet", "warehouse", "route", "of"]
        var seed: UInt64 = 42
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        let speakers = ["Avery Webb", "Sam Carter", "Ana Ruiz", "Speaker C", "Lee Park"]
        let records = (0..<200).map { i in
            call("p\(i)", daysAgo: Double(i % 300), seconds: 30, (0..<20).map { _ in
                (speakers[next() % speakers.count], (0..<10).map { _ in vocabulary[next() % vocabulary.count] }.joined(separator: " "))
            })
        }
        XCTAssertEqual(records.reduce(0) { $0 + $1.utterances.reduce(0) { $0 + $1.text.split(separator: " ").count } }, 40_000)
        let began = Date()
        _ = SignaturePhrases.compute(records: records, saved: saved, owner: owner, names: [], now: now)
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
    }
}
