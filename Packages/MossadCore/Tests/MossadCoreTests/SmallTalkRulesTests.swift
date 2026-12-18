import XCTest
@testable import MossadCore

/// Small talk: the rules of the list and of "Ask about", and the files.
final class SmallTalkRulesTests: XCTestCase {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let t0 = SmallTalkRulesTests.t0
    private var root: URL!
    private var paths: Paths { Paths(root: root) }
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("smalltalk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    static func fact(_ text: String, person: String = "p1", call: String = "c1", at: TimeInterval = 10, days: Double = 0, kind: SmallTalkFact.Kind = .trip,
                     ask: String? = nil, day: Date? = nil) -> SmallTalkFact {
        let date = t0.addingTimeInterval(days * 86_400)
        return SmallTalkFact(person: person, callID: call, date: date, pointer: PersonaPointer(callID: call, at: at, line: "ab\(Int(at))"), text: text,
                             kind: kind, day: day, ask: ask)
    }

    private func fact(_ text: String, person: String = "p1", call: String = "c1", at: TimeInterval = 10, days: Double = 0, kind: SmallTalkFact.Kind = .trip,
                      ask: String? = nil, day: Date? = nil) -> SmallTalkFact {
        Self.fact(text, person: person, call: call, at: at, days: days, kind: kind, ask: ask, day: day)
    }

    // MARK: One fact for a subject

    func testADeletedLineNeverComesBack() {
        let f = fact("Sam goes to Italy in January.")
        XCTAssertTrue(SmallTalkRules.merge(existing: [], new: [f], deleted: [f.pointer]).isEmpty)
        XCTAssertTrue(SmallTalkRules.merge(existing: [f], new: [], deleted: [f.pointer]).isEmpty)
        // "Transcribe again" gives the line other words or a start a moment off: it is still that line.
        let again = PersonaPointer(callID: "c1", at: 10.8, line: "ffff")
        XCTAssertTrue(SmallTalkRules.isMarked(again, by: [f.pointer]))
        XCTAssertTrue(SmallTalkRules.isMarked(PersonaPointer(callID: "c1", at: 300, line: f.pointer.line), by: [f.pointer]))
        XCTAssertFalse(SmallTalkRules.isMarked(PersonaPointer(callID: "c1", at: 40, line: "ffff"), by: [f.pointer]))
        XCTAssertFalse(SmallTalkRules.isMarked(PersonaPointer(callID: "c2", at: 10, line: f.pointer.line), by: [f.pointer]), "another call is another line")
    }

    func testANewerFactOfTheSameSubjectReplacesTheOlder() {
        let old = fact("Sam plans a trip to Italy with family.", call: "c1", days: 0)
        let new = fact("Sam booked the Italy trip for January.", call: "c2", days: 10)
        XCTAssertEqual(SmallTalkRules.merge(existing: [old], new: [new], deleted: []).map(\.id), [new.id])
        XCTAssertEqual(SmallTalkRules.merge(existing: [new], new: [old], deleted: []).map(\.id), [new.id], "an older line never replaces a newer one")
        let pet = fact("Sam adopted a dog for the Italy trip.", call: "c3", days: 12, kind: .pet)
        XCTAssertEqual(Set(SmallTalkRules.merge(existing: [old], new: [pet], deleted: []).map(\.id)), [old.id, pet.id], "another kind is another subject")
        let other = fact("Sam plans a trip to Italy with family.", person: "p2", call: "c4", days: 20)
        XCTAssertEqual(SmallTalkRules.merge(existing: [old], new: [other], deleted: []).count, 2, "another person is another subject")
    }

    func testOneSharedWordOrAMonthIsNotTheSameSubject() {
        let spain = fact("Sam takes a trip to Spain in January.", call: "c1", days: 0)
        let italy = fact("Sam takes a trip to Italy in January.", call: "c2", days: 3)
        XCTAssertEqual(SmallTalkRules.merge(existing: [spain], new: [italy], deleted: []).count, 2)
        XCTAssertEqual(SmallTalkRules.contentWords("Sam takes a trip to Italy in January."), ["trip", "italy"],
                       "not the name, not a short word, not a word of when")
    }

    func testTheSameLineTwiceIsOneFactAndKeepsThatItWasAsked() {
        var a = fact("Sam goes to Italy in January.", ask: "the trip to Italy")
        a.asked = t0
        var b = fact("Sam goes to Italy for two weeks.", ask: "the trip to Italy")
        XCTAssertEqual(a.id, b.id)
        let merged = SmallTalkRules.merge(existing: [a], new: [b], deleted: [])
        XCTAssertEqual(merged.map(\.text), [b.text])
        XCTAssertEqual(merged.first?.asked, t0, "the owner made a point of it: the new reading does not ask again")
        b.asked = nil
        XCTAssertEqual(SmallTalkRules.merge(existing: [], new: [a, b], deleted: []).count, 1)
    }

    // MARK: What shows

    func testOnlySixShowNewestFirst() {
        let facts = (0..<8).map { fact("Sam has hobby number \($0).", call: "c\($0)", days: Double($0), kind: .hobby) }
        XCTAssertEqual(SmallTalkRules.shown(facts.shuffled()).map(\.callID), ["c7", "c6", "c5", "c4", "c3", "c2"])
        XCTAssertEqual(SmallTalkRules.shownLimit, 6)
    }

    func testAskAboutTakesTwoFreshFactsWithAPhraseAComingDayFirst() {
        let now = t0.addingTimeInterval(50 * 86_400)
        let day = { (d: Double) in self.calendar.startOfDay(for: now.addingTimeInterval(d * 86_400)) }
        let recent = fact("Sam got a puppy.", call: "a", days: 45, kind: .pet, ask: "the new puppy")
        let soon = fact("Sam goes to Italy.", call: "b", days: 0, ask: "the trip to Italy", day: day(20))
        let sooner = fact("Sam runs a race.", call: "c", days: 1, kind: .hobby, ask: "the race", day: day(5))
        let past = fact("Sam had a party.", call: "d", days: 49, ask: "the party", day: day(-8))
        let stale = fact("Sam went sailing.", call: "e", days: 2, kind: .hobby, ask: "the sailing")
        let noPhrase = fact("Sam bakes bread.", call: "f", days: 49, kind: .food)
        let far = fact("Sam plans a move.", call: "g", days: 1, kind: .home, ask: "the move", day: day(70))
        let lastWeek = fact("Sam ran a relay.", call: "h", days: 3, kind: .hobby, ask: "the relay", day: day(-6))
        let asks = SmallTalkRules.askAbout([recent, soon, sooner, past, stale, noPhrase, far], now: now, calendar: calendar)
        XCTAssertEqual(asks.map(\.callID), ["c", "b"], "a day still to come first, the nearest first, two at most")
        XCTAssertEqual(SmallTalkRules.askAbout([recent, past, stale, noPhrase, far], now: now, calendar: calendar).map(\.callID), ["a"],
                       "a day more than 7 days past is never an ask-about, even when said a day ago; no phrase, no ask; said long ago with a far day, none")
        XCTAssertEqual(SmallTalkRules.askAbout([lastWeek, recent], now: now, calendar: calendar).map(\.callID), ["a", "h"],
                       "a day of the last week is fresh, after the newest said")
        var asked = sooner
        asked.asked = now
        XCTAssertEqual(SmallTalkRules.askAbout([asked, soon], now: now, calendar: calendar).map(\.callID), ["b"], "a fact the owner made a point of asks no more")
        XCTAssertEqual(SmallTalkRules.askWords(soon), "Ask about the trip to Italy")
        XCTAssertNil(SmallTalkRules.askWords(noPhrase))
    }

    // MARK: A fact keeps its proof

    private func person(_ name: String, owner: Bool = false) -> Person { Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: t0) }

    func testAFactStandsOnlyWhileItsLineIsStillThatPersonsLine() {
        let sam = person("Sam Carter"), lee = person("Lee Park"), avery = person("Avery Webb", owner: true)
        let saved = CoachPeople(people: [avery, sam, lee])
        var r = CallRecord(id: "c1", platform: .zoom, bundleID: "", start: t0, end: t0.addingTimeInterval(1800), status: .written)
        r.speakerNames = ["me:A": "Avery Webb", "them:A": "Sam Carter"]
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 5, text: "Any plans?"),
                        Utterance(track: .them, speakerLabel: "A", start: 6, end: 12, text: "We fly to Italy in January.")]
        let f = SmallTalkFact(person: sam.id.rawValue, callID: "c1", date: t0, pointer: PersonaPointer(callID: "c1", utterance: r.utterances[1]),
                              text: "Sam flies to Italy in January.", kind: .trip)
        XCTAssertEqual(SmallTalkRules.standing([f], records: ["c1": r], saved: saved), [f])
        XCTAssertTrue(SmallTalkRules.standing([f], records: [:], saved: saved).isEmpty, "the meeting is gone")
        var renamed = r
        renamed.speakerNames["them:A"] = "Lee Park"
        XCTAssertTrue(SmallTalkRules.standing([f], records: ["c1": renamed], saved: saved).isEmpty, "the voice is another person's now")
        var again = r
        again.utterances[1].text = "We are flying to Italy in January."
        XCTAssertTrue(SmallTalkRules.standing([f], records: ["c1": again], saved: saved).isEmpty, "the line has other words now")
    }

    // MARK: Files

    func testAnUnknownKindReadsAsOtherAndTheFileKeepsEachField() throws {
        var f = fact("Sam goes to Italy in January.", ask: "the trip to Italy", day: t0.addingTimeInterval(86_400))
        f.asked = t0
        let data = try JSONEncoder.coach.encode(f)
        XCTAssertEqual(try JSONDecoder.coach.decode(SmallTalkFact.self, from: data), f)
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"trip\"", with: "\"beekeeping\"")
        XCTAssertEqual(try JSONDecoder.coach.decode(SmallTalkFact.self, from: Data(json.utf8)).kind, .other)
        XCTAssertEqual(SmallTalkFact.Kind.familyEvent.rawValue, "family_event")
    }

    func testTheFilesAreApartFromThePersonaFilesAndOnlyTheOwnerReadsThem() throws {
        let store = SmallTalkStore(paths: paths)
        XCTAssertEqual(store.directory.path, paths.coach.appendingPathComponent("smalltalk").path)
        try store.add([fact("Sam goes to Italy in January.", person: "p1")])
        let file = store.directory.appendingPathComponent("p1.json")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        let folder = try FileManager.default.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(folder?.intValue, 0o700)
        XCTAssertEqual(store.facts(of: "p1").map(\.text), ["Sam goes to Italy in January."])
        XCTAssertEqual(store.people(), ["p1"])
        XCTAssertTrue(PersonaStore(paths: paths).people().isEmpty, "nothing that lists the persona files reads one")
        XCTAssertTrue(PersonaStore(paths: paths).all().isEmpty)
    }

    func testANewerFileIsReadAndNeverSaved() throws {
        let store = SmallTalkStore(paths: paths)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let newer = #"{"version":2,"person":"p1","facts":[{"id":"x","person":"p1","callID":"c1","date":"2027-01-15T08:00:00Z","pointer":{"callID":"c1","at":3,"line":"abc"},"text":"Sam keeps bees.","kind":"beekeeping","later":true},{"shape":"of a later build"}],"deleted":[],"later":1}"#
        let file = store.directory.appendingPathComponent("p1.json")
        try Data(newer.utf8).write(to: file)
        let facts = store.facts(of: "p1")
        XCTAssertEqual(facts.map(\.text), ["Sam keeps bees."])
        XCTAssertEqual(facts.first?.kind, .other)
        XCTAssertEqual(try store.add([fact("Sam goes to Italy.", person: "p1"), fact("Ana bakes bread.", person: "p2", kind: .food)]), ["p1"],
                       "the file of a later build is left alone, and the others are saved")
        XCTAssertEqual(store.facts(of: "p2").count, 1)
        XCTAssertThrowsError(try store.delete(factID: "x"))
        XCTAssertThrowsError(try store.markAsked(factID: "x", at: t0))
        store.forget(callID: "c1")
        XCTAssertEqual(try store.replace(callID: "c1", with: []), ["p1"])
        XCTAssertEqual(try Data(contentsOf: file), Data(newer.utf8), "never saved over")
    }

    func testADamagedFileIsSetAsideNeverOverwritten() throws {
        let store = SmallTalkStore(paths: paths)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.directory.appendingPathComponent("p1.json"))
        XCTAssertTrue(store.facts(of: "p1").isEmpty)
        var names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("p1.unreadable") }, "\(names)")
        XCTAssertEqual(store.people(), [], "a file set aside is no person")
        try Data("{".utf8).write(to: store.directory.appendingPathComponent("p1.json"))
        XCTAssertTrue(try store.add([fact("Sam goes to Italy.", person: "p1")]).isEmpty)
        XCTAssertEqual(store.facts(of: "p1").count, 1, "the person starts again beside the copy set aside")
        names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("p1.unreadable") }.count, 2, "\(names)")
    }

    func testADeleteLeavesAMarkSoTheLineNeverGivesItAgain() throws {
        let store = SmallTalkStore(paths: paths)
        let f = fact("Sam goes to Italy in January.")
        try store.add([f])
        XCTAssertTrue(try store.delete(factID: f.id))
        XCTAssertFalse(try store.delete(factID: f.id), "nothing to delete")
        XCTAssertTrue(store.facts(of: "p1").isEmpty)
        try store.add([f])
        XCTAssertTrue(store.facts(of: "p1").isEmpty, "the mark holds")
        try store.replace(callID: "c1", with: [f])
        XCTAssertTrue(store.facts(of: "p1").isEmpty, "also when the call is read again")
        XCTAssertEqual(store.people(), ["p1"], "the file stays for its mark")
    }

    func testAMarkOfOnePersonHoldsWhenTheLineBecomesAnotherPersons() throws {
        let store = SmallTalkStore(paths: paths)
        let f = fact("Sam goes to Italy in January.", person: "p1")
        try store.add([f])
        try store.delete(factID: f.id)
        var moved = f
        moved.person = "p2"
        try store.add([moved])
        XCTAssertTrue(store.facts(of: "p2").isEmpty, "the line was deleted, whoever it belongs to now")
    }

    func testACallReadAgainReplacesItsOwnFactsAndOnlyThose() throws {
        let store = SmallTalkStore(paths: paths)
        let a = fact("Sam goes to Italy.", person: "p1", call: "c1")
        let b = fact("Ana keeps bees.", person: "p2", call: "c1", at: 20, kind: .hobby)
        let c = fact("Ana bakes bread.", person: "p2", call: "c2", days: 1, kind: .food)
        try store.add([a, b, c])
        try store.markAsked(factID: a.id, at: t0)
        var again = fact("Sam goes to Italy for two weeks.", person: "p1", call: "c1")
        again.ask = "the trip to Italy"
        let cat = fact("Sam got a cat.", person: "p1", call: "c1", at: 30, kind: .pet)
        try store.replace(callID: "c1", with: [again, cat])
        XCTAssertEqual(Set(store.facts(of: "p1").map(\.text)), ["Sam goes to Italy for two weeks.", "Sam got a cat."])
        XCTAssertEqual(store.facts(of: "p1").first { $0.id == a.id }?.asked, t0)
        XCTAssertEqual(store.facts(of: "p2").map(\.id), [c.id], "the line of the call that gives no fact now goes")
        try store.replace(callID: "c2", with: [])
        XCTAssertEqual(store.people(), ["p1"], "an empty file goes")
    }

    func testAForgottenCallTakesItsFactsAndMarksFromEachPerson() throws {
        let store = SmallTalkStore(paths: paths)
        let a = fact("Sam goes to Italy.", person: "p1", call: "c1")
        let b = fact("Ana keeps bees.", person: "p2", call: "c1", kind: .hobby)
        let c = fact("Ana bakes bread.", person: "p2", call: "c2", kind: .food)
        let gone = fact("Ana got a cat.", person: "p2", call: "c1", at: 40, kind: .pet)
        try store.add([a, b, c, gone])
        try store.delete(factID: gone.id)
        var ledger = SmallTalkLedger()
        ledger.calls = ["c1": "v1|x", "c2": "v1|y"]
        ledger.failures = ["c1": 2]
        ledger.save(to: store.directory)
        store.forget(callID: "c1")
        store.forget(callID: "c1")
        XCTAssertTrue(store.facts(of: "p1").isEmpty)
        XCTAssertEqual(store.facts(of: "p2").map(\.id), [c.id])
        XCTAssertTrue(try XCTUnwrap(store.load("p2")).deleted.isEmpty, "the marks of the call go too")
        XCTAssertEqual(store.people(), ["p2"], "an empty file goes, and the ledger is no person")
        XCTAssertEqual(SmallTalkLedger.load(from: store.directory).calls, ["c2": "v1|y"])
        XCTAssertTrue(SmallTalkLedger.load(from: store.directory).failures.isEmpty)
        store.delete(person: "p2")
        XCTAssertEqual(store.people(), [])
    }

    func testADeletedPersonLeavesNoFileAndNoCopySetAside() throws {
        let store = SmallTalkStore(paths: paths)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.directory.appendingPathComponent("p1.json"))
        _ = store.facts(of: "p1")
        try store.add([fact("Sam goes to Italy.", person: "p1"), fact("Ana bakes bread.", person: "p10", kind: .food)])
        try Data("{".utf8).write(to: store.directory.appendingPathComponent("p10.json"))
        _ = store.facts(of: "p10")
        store.delete(person: "p1")
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertFalse(names.contains { $0.hasPrefix("p1.") }, "\(names)")
        XCTAssertTrue(names.contains { $0.hasPrefix("p10.unreadable") }, "another person's copy stays: \(names)")
    }

    func testFactsOfAPersonAreNewestFirstWithTheFilesOfTheRecordsTheyTookIn() throws {
        var sam = person("Sam Carter")
        var old = person("Samuel Carter")
        old.mergedInto = sam.id
        sam.doNotProfile = false
        let saved = CoachPeople(people: [person("Avery Webb", owner: true), sam, old])
        let store = SmallTalkStore(paths: paths)
        let first = fact("Sam plans a trip to Italy with family.", person: old.id.rawValue, call: "c1", days: 1)
        let dog = fact("Sam got a dog.", person: old.id.rawValue, call: "c1", at: 50, days: 1, kind: .pet)
        let second = fact("Sam booked the Italy trip for January.", person: sam.id.rawValue, call: "c2", days: 5)
        let bees = fact("Sam keeps bees.", person: sam.id.rawValue, call: "c3", days: 9, kind: .hobby)
        try store.add([first, dog, second, bees])
        try store.delete(factID: bees.id)
        XCTAssertEqual(store.facts(of: sam.id.rawValue, saved: saved).map(\.id), [second.id, dog.id], "one fact for a subject, across both files")
        XCTAssertEqual(store.facts(of: sam.id.rawValue).map(\.id), [second.id], "with no people store, the person's own file")
        XCTAssertTrue(try store.delete(factID: dog.id), "a fact is deleted where it is")
        sam.doNotProfile = true
        XCTAssertTrue(store.facts(of: sam.id.rawValue, saved: CoachPeople(people: [sam, old])).isEmpty, "no read is kept on this person")
    }
}
