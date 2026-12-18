import XCTest
@testable import MossadCore

/// The coach's read on one person: goals, how to communicate with them, how they communicate, and what else
/// the calls show, kept up to date across calls.
final class PersonBriefTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func call(_ id: String, daysAgo: Double, with people: [String], line: String = "I need the numbers by Friday.") -> CallRecord {
        let start = t0.addingTimeInterval(-daysAgo * 86_400)
        var r = CallRecord(id: id, platform: .meet, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .written)
        r.speakerNames["me:A"] = "Dana"
        r.utterances = [Utterance(track: .me, speakerLabel: "A", start: 0, end: 10, text: "Morning.")]
        for (i, p) in people.enumerated() {
            let label = String(UnicodeScalar(UInt8(65 + i)))
            r.speakerNames["them:\(label)"] = p
            r.utterances.append(Utterance(track: .them, speakerLabel: label, start: 12, end: 40, text: "\(p.split(separator: " ")[0]): \(line)"))
        }
        r.summary = "Budget review for \(id)."
        return r
    }

    private let output: [String: Any] = [
        "headline": "Lead with the number, then the reason.",
        "sections": [
            ["title": "Goals", "points": [["text": "Wants a budget finance trusts.", "call_id": "c2"]]],
            ["title": "How to communicate with them", "points": [["text": "Send numbers before the call.", "call_id": ""],
                                                                 ["text": "Made up.", "call_id": "nope"]]],
        ],
    ]

    func testTheOwnersReadComesFromTheirCallsAndKeepsOnlyRealSources() async throws {
        let model = FakeModel(output: output)
        var profile = CoachProfile()
        profile.summary = "Dana leads with questions."
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale"]), call("c2", daysAgo: 1, with: ["Jordan Hale", "Jo Park"]),
                       call("c3", daysAgo: 2, with: ["Jo Park"])]
        let brief = try await PersonBriefWriter(llm: model, ownerName: "Dana").brief(for: "Dana", records: records, profile: profile, now: t0)
        XCTAssertEqual(brief.headline, "Lead with the number, then the reason.")
        XCTAssertEqual(brief.sections.map(\.title), ["Goals", "How to communicate with them"])
        XCTAssertEqual(brief.sections[0].points[0].callID, "c2")
        XCTAssertNil(brief.sections[1].points[0].callID, "no source")
        XCTAssertNil(brief.sections[1].points[1].callID, "a call it never read is dropped as a source")
        XCTAssertEqual(brief.calls, 3, "every call is a call with the owner")
        XCTAssertEqual(brief.updated, t0)
        XCTAssertTrue(model.user.contains("c1") && model.user.contains("c3"))
        XCTAssertTrue(model.user.contains("Morning."), "the owner's own words")
        XCTAssertFalse(model.user.contains("I need the numbers by Friday."), "not the other people's words")
        XCTAssertTrue(model.user.contains("Dana leads with questions."), "the coach's profile of the owner")
        XCTAssertTrue(model.system.contains("Someone who works with Dana"), model.system)
        XCTAssertTrue(model.system.contains("write \"he\" or \"she\" when the first name"), model.system)
        XCTAssertFalse(model.system.lowercased().contains("pronoun"), "the owner's rule: that word is nowhere")
    }

    func testTheOwnersReadIsShortAndKeepsItsOwnStyle() async throws {
        let long: [String: Any] = [
            "headline": "Be exact and brief.",
            "sections": (1...6).map { i in ["title": "S\(i)", "points": (1...4).map { ["text": "P\($0)", "call_id": ""] }] as [String: Any] },
        ]
        let model = FakeModel(output: long)
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale"]), call("c2", daysAgo: 1, with: ["Jordan Hale"])]
        let brief = try await PersonBriefWriter(llm: model, ownerName: "Dana").brief(for: "Dana", records: records, profile: CoachProfile(), now: t0)
        XCTAssertEqual(brief.sections.count, PersonBriefWriter.maxSections)
        XCTAssertTrue(brief.sections.allSatisfy { $0.points.count <= PersonBriefWriter.maxPoints })
        XCTAssertEqual(brief.style, PersonBrief.ownerStyle, "the owner's read keeps the style of before")
        XCTAssertTrue(brief.shows(ofOwner: true))
        XCTAssertTrue(model.system.contains("How to engage them"))
        XCTAssertTrue(model.system.contains("not the tasks"))
    }

    func testTheOlderWriterWritesNoReadOfAnotherPerson() async throws {
        let model = FakeModel(output: output)
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale"]), call("c2", daysAgo: 1, with: ["Jordan Hale"])]
        do {
            _ = try await PersonBriefWriter(llm: model, ownerName: "Dana").brief(for: "Jordan Hale", records: records, profile: CoachProfile(), now: t0)
            XCTFail("a read of another person in the older form")
        } catch is PersonBriefWriter.NotTheOwner {}
        XCTAssertEqual(model.user, "", "no request")
    }

    func testOnlyTheOwnersReadIsDueHere() {
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale"]), call("c2", daysAgo: 1, with: ["Jordan Hale"])]
        XCTAssertEqual(PersonBriefWriter.due(profile: CoachProfile(), records: records, owner: "Dana", now: t0), ["Dana"],
                       "Jordan has two calls and no read, and is not due here")
        XCTAssertEqual(PersonBriefWriter.due(profile: CoachProfile(), records: [records[0]], owner: "Dana", now: t0), [], "two calls or more")
    }

    func testTheOwnersReadOfNowIsNotWrittenAgainByTheNewStyle() {
        var profile = CoachProfile()
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale"]), call("c2", daysAgo: 1, with: ["Jordan Hale"])]
        profile.people["Dana"] = CoachPerson(note: "", calls: 0, lastSeen: t0)
        profile.people["Dana"]!.brief = PersonBrief(headline: "H", sections: [], calls: 2, updated: t0, style: 2)
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: records, owner: "Dana", now: t0), [],
                       "style 2 is the owner's style of now: no new call, no new read")
        profile.people["Dana"]!.brief?.style = 1
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: records, owner: "Dana", now: t0), ["Dana"], "an older style of the owner's read")
        var old = PersonBrief(headline: "H", sections: [], calls: 2, updated: t0.addingTimeInterval(-600), style: 2)
        old.style = 2
        profile.people["Dana"]!.brief?.style = 2
        profile.people["Jordan Hale"] = CoachPerson(note: "", calls: 2, lastSeen: t0)
        profile.people["Jordan Hale"]!.brief = old
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: records, owner: "Dana", now: t0), [], "another person's older read is not this writer's")
    }

    func testAReviewKeepsThePersonsBrief() {
        var profile = CoachProfile()
        profile.people["Jordan Hale"] = CoachPerson(note: "Old", calls: 1, lastSeen: t0)
        profile.people["Jordan Hale"]!.brief = PersonBrief(headline: "H", sections: [], calls: 1, updated: t0)
        let review = CoachReview(headline: "", overview: "", strengths: [], improvements: [], focusProgress: nil)
        profile.apply(CoachProfileUpdate(summary: "", focus: "", patterns: [], people: [CoachPersonUpdate(name: "Jordan Hale", note: "New")]),
                      review: review, callID: "c", title: "T", at: t0)
        XCTAssertEqual(profile.people["Jordan Hale"]?.note, "New")
        XCTAssertEqual(profile.people["Jordan Hale"]?.brief?.headline, "H")
    }

    func testTheOwnersReadIsDueAfterANewCallAtMostOnceADay() {
        var profile = CoachProfile()
        let records = [call("c1", daysAgo: 3, with: ["Jordan Hale", "Jo Park"]), call("c2", daysAgo: 1, with: ["Jordan Hale"])]
        profile.people["Dana"] = CoachPerson(note: "", calls: 0, lastSeen: t0)
        profile.people["Dana"]!.brief = PersonBrief(headline: "H", sections: [], calls: 2, updated: t0.addingTimeInterval(-3600), style: 2)
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: records, owner: "Dana", now: t0), [], "no new call since")
        let newer = records + [call("c4", daysAgo: 0.01, with: ["Jordan Hale"])]
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: newer, owner: "Dana", now: t0), [], "updated less than a day ago")
        XCTAssertEqual(PersonBriefWriter.due(profile: profile, records: newer, owner: "Dana", now: t0.addingTimeInterval(86_400)), ["Dana"])
    }
}
