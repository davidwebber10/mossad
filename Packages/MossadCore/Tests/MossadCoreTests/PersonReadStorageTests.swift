import XCTest
@testable import MossadCore

/// The read as it is stored and shown: the new fields of a point, a file of another shape, which read shows, and
/// what leaves the Mac.
final class PersonReadStorageTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func person(_ name: String, owner: Bool = false) -> Person { Person(displayName: name, isOwner: owner, origin: .voiceNaming, at: t0) }
    private lazy var avery = person("Avery Webb", owner: true)
    private lazy var sam = person("Sam Carter")
    private lazy var ana = person("Ana Ruiz")

    private func pointer(_ call: String, _ at: Double = 12) -> PersonaPointer { PersonaPointer(callID: call, at: at, line: "abcdef012345") }

    func testAPointKeepsItsMomentsItsTryAndTheInsightItRestsOn() throws {
        let insight = PersonBrief.Point(text: "A short yes from Sam means Sam is listening.", moments: [pointer("c1"), pointer("c2"), pointer("c3")])
        let advice = PersonBrief.Point(text: "Wait for Sam to say the plan back.", moments: insight.moments ?? [], say: "Ask Sam to say it back.", restsOn: insight.id)
        var brief = PersonBrief(headline: "Sam decides by saying the plan back.", sections: [
            PersonBrief.Section(title: "How Sam thinks", points: [insight]), PersonBrief.Section(title: "How to engage them", points: [advice]),
        ], calls: 9, updated: t0)
        brief.headlineMoments = [pointer("c4")]
        let back = try JSONDecoder.coach.decode(PersonBrief.self, from: JSONEncoder.coach.encode(brief))
        XCTAssertEqual(back, brief)
        XCTAssertEqual(back.style, 3)
        XCTAssertEqual(back.sections[1].points[0].restsOn, insight.id)
        XCTAssertEqual(insight.callID, "c1", "an older build links the point to the call of its first moment")
        XCTAssertEqual(insight.id, PersonBrief.Point.id(of: "a short  yes from sam means sam is listening."), "the same words, the same id")
        XCTAssertTrue(brief.text.contains("Try: Ask Sam to say it back."))
    }

    func testAReadOfAnOlderShapeAndOfALaterShapeBothRead() throws {
        let older = #"{"headline":"H","sections":[{"title":"T","points":[{"text":"P","callID":"c1"}]}],"calls":2,"updated":"2027-01-15T08:00:00Z","style":2}"#
        let a = try JSONDecoder.coach.decode(PersonBrief.self, from: Data(older.utf8))
        XCTAssertEqual(a.sections[0].points[0].text, "P")
        XCTAssertNil(a.sections[0].points[0].moments)
        XCTAssertEqual(a.style, 2)
        // A later build: moments in another form, a field of another type, a point with no words, a new key.
        let later = #"""
        {"headline":"H","calls":"many","style":4,"future":{"a":1},"sections":[{"title":"T","points":[
          {"text":"Kept","moments":[{"callID":"c1","at":3,"line":"aa"},"M7",{"at":1}],"say":7,"restsOn":["x"],"id":"r1"},
          {"moments":[]}, "loose"]}, 12]}
        """#
        let b = try JSONDecoder.coach.decode(PersonBrief.self, from: Data(later.utf8))
        XCTAssertEqual(b.sections.count, 1)
        XCTAssertEqual(b.sections[0].points.map(\.text), ["Kept"])
        XCTAssertEqual(b.sections[0].points[0].moments, [PersonaPointer(callID: "c1", at: 3, line: "aa")])
        XCTAssertNil(b.sections[0].points[0].say)
        XCTAssertEqual(b.calls, 0)
        // The memory keeps its file when one person's read is not an object at all.
        let memory = #"{"summary":"S","people":{"Sam Carter":{"note":"N","calls":2,"lastSeen":"2027-01-15T08:00:00Z","brief":"gone"}}}"#
        let profile = try JSONDecoder.coach.decode(CoachProfile.self, from: Data(memory.utf8))
        XCTAssertEqual(profile.people["Sam Carter"]?.note, "N")
        XCTAssertEqual(profile.people["Sam Carter"]?.brief?.shows(ofOwner: false), false)
    }

    func testAReadOfAnotherPersonShowsOnlyInTheStyleOfNow() {
        let old = PersonBrief(headline: "Bring a clear recommendation.", sections: [], calls: 4, updated: t0, style: 2)
        XCTAssertFalse(old.shows(ofOwner: false))
        XCTAssertTrue(old.shows(ofOwner: true), "the owner's read keeps its style")
        var first = old
        first.style = nil
        XCTAssertFalse(first.shows(ofOwner: false))
        XCTAssertTrue(PersonBrief(headline: "H", sections: [], calls: 6, updated: t0).shows(ofOwner: false))
        XCTAssertFalse(PersonBrief(headline: "", sections: [], calls: 6, updated: t0).shows(ofOwner: false), "nothing to show")
    }

    private func memory() -> CoachProfile {
        var p = CoachProfile()
        p.people["Avery Webb"] = CoachPerson(note: "", calls: 0, lastSeen: t0)
        p.people["Avery Webb"]!.brief = PersonBrief(headline: "OWNER READ", sections: [], calls: 9, updated: t0, style: 2)
        p.people["Sam Carter"] = CoachPerson(note: "Sam note", calls: 4, lastSeen: t0)
        p.people["Sam Carter"]!.brief = PersonBrief(headline: "SAM OLD READ", sections: [], calls: 4, updated: t0, style: 2)
        p.people["Sam Carter"]!.person = sam.id.rawValue
        p.people["Ana Ruiz"] = CoachPerson(note: "", calls: 7, lastSeen: t0)
        p.people["Ana Ruiz"]!.brief = PersonBrief(headline: "ANA NEW READ", sections: [], calls: 7, updated: t0)
        p.people["Lee Park"] = CoachPerson(note: "", calls: 2, lastSeen: t0)
        p.people["Lee Park"]!.brief = PersonBrief(headline: "LEE OLD READ", sections: [], calls: 2, updated: t0, style: 2)
        return p
    }

    func testAStyleTwoReadOfAnotherPersonDoesNotShowAndTheOwnersDoes() {
        let saved = CoachPeople(people: [avery, sam, ana])
        let shown = memory().withoutCoachData(on: saved)
        XCTAssertEqual(shown.people["Avery Webb"]?.brief?.headline, "OWNER READ", "the owner's read is not hidden")
        XCTAssertEqual(shown.people["Avery Webb"]?.brief?.style, 2, "and not rewritten")
        XCTAssertNil(shown.people["Sam Carter"]?.brief)
        XCTAssertEqual(shown.people["Sam Carter"]?.note, "Sam note", "the note stays")
        XCTAssertEqual(shown.people["Ana Ruiz"]?.brief?.headline, "ANA NEW READ")
        XCTAssertNil(shown.people["Lee Park"]?.brief, "a name that is no saved person is another person too")
        XCTAssertEqual(memory().people["Sam Carter"]?.brief?.headline, "SAM OLD READ", "a view: the memory keeps it")
    }

    func testWithNoOwnerInTheStoreTheNameInSettingsSaysWhoTheOwnerIs() {
        let saved = CoachPeople(people: [sam, ana])
        let unknown = memory().withoutCoachData(on: saved)
        XCTAssertEqual(unknown.people["Avery Webb"]?.brief?.headline, "OWNER READ")
        XCTAssertNil(unknown.people["Sam Carter"]?.brief, "a note with a person id is another person's")
        XCTAssertNotNil(unknown.people["Lee Park"]?.brief, "it may be the owner's: unknown is not false")
        let named = memory().withoutCoachData(on: saved, owner: "Avery Webb")
        XCTAssertEqual(named.people["Avery Webb"]?.brief?.headline, "OWNER READ")
        XCTAssertNil(named.people["Lee Park"]?.brief)
        XCTAssertEqual(memory().withoutCoachData(on: .none).people["Avery Webb"]?.brief?.headline, "OWNER READ")
    }

    func testTheCopyThatLeavesTheMacHasNoStyleTwoReadOfAnotherPerson() {
        let text = String(decoding: SharedPayload.profile(memory(), people: [avery, sam, ana]).data, as: UTF8.self)
        XCTAssertTrue(text.contains("OWNER READ"))
        XCTAssertTrue(text.contains("ANA NEW READ"))
        XCTAssertFalse(text.contains("SAM OLD READ"))
        XCTAssertFalse(text.contains("LEE OLD READ"))
    }
}
