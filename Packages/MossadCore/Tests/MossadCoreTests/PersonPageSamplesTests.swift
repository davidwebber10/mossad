import XCTest
@testable import MossadCore

/// The made-up pages a preview shows (`MOSSAD_PERSON_PAGE=<file>`), in `eval/person-page`. They are made from the
/// test world, so each is a page the maker can really give. Set `MOSSAD_PERSON_PAGE_SAMPLES` to a folder to write
/// them again.
final class PersonPageSamplesTests: XCTestCase {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("eval/person-page")
    private let now = PersonPageWorld.now
    private let calendar = PersonPageWorld.calendar

    /// The states by file name. "Covered" is the full page while the owner shares the screen (`MOSSAD_SHARING=1`).
    private func samples() throws -> [String: PersonPageData] {
        let world = try PersonPageWorld(root: tempDirectory())
        let full = try XCTUnwrap(world.tools().personPage("id-sam", calendar: calendar))

        var thin = PersonPageData(person: full.person, name: full.name, first: full.first, showsRead: true)
        thin.pulse = PersonPulse.make(starts: [40, 26, 5].map { now.addingTimeInterval(-$0 * 86_400) }, now: now, calendar: calendar)

        var under = thin
        under.oneOnOne = true
        under.talk = full.talk
        under.readNeeds = "Mossad needs more calls with Sam for a read: 3 of 5"

        var oneTile = full
        oneTile.archetype?.kryptonite = ""
        oneTile.archetype?.kryptoniteTrait = nil
        return ["full": full, "thin": thin, "under-the-bar": under, "one-tile": oneTile]
    }

    func testTheSamplesAreWrittenWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["MOSSAD_PERSON_PAGE_SAMPLES"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, page) in try samples() {
            try PersonPageData.sampleFile(page, made: now).write(to: folder.appendingPathComponent("\(name).json"), options: .atomic)
        }
    }

    private func committed(_ name: String) throws -> PersonPageData {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("\(name).json"))
        return try XCTUnwrap(PersonPageData.sample(data, now: now), "\(name).json does not read")
    }

    func testTheFullSampleHasEveryPart() throws {
        let p = try committed("full")
        XCTAssertEqual([p.name, p.first], ["Sam Carter", "Sam"])
        XCTAssertTrue(p.showsRead)
        let archetype = try XCTUnwrap(p.archetype)
        XCTAssertFalse(archetype.superpower.isEmpty)
        XCTAssertFalse(archetype.kryptonite.isEmpty)
        XCTAssertEqual(p.archetypeChips.count, 3)
        XCTAssertEqual(p.dials.count, 6)
        XCTAssertTrue(p.dials.contains { $0.person == nil }, "one dial with no dot, for the legend")
        XCTAssertTrue(p.dials.contains { $0.owner != nil })
        XCTAssertEqual(p.pairs.map(\.kind), [.differs, .differs, .matches])
        XCTAssertNotNil(p.talk?.share)
        XCTAssertNotNil(p.talk?.cutIns)
        XCTAssertNotNil(p.talk?.questions)
        XCTAssertEqual(p.pulse?.weeks.count, 26)
        XCTAssertNotNil(p.pulse?.stateWords)
        XCTAssertEqual(p.phrases.count, 6)
        XCTAssertGreaterThanOrEqual(p.smallTalk.count, 3)
        XCTAssertEqual(p.askAbout.count, 2)
        let read = try XCTUnwrap(p.read)
        XCTAssertEqual(read.sections.count, 5)
        XCTAssertTrue(read.sections.flatMap(\.points).contains { $0.say != nil }, "a point with Try")
        XCTAssertFalse(try XCTUnwrap(p.headlineDetail).proofs.isEmpty)
        XCTAssertTrue(read.sections.flatMap(\.points).allSatisfy { p.detail(of: $0)?.count != nil })
        XCTAssertNil(p.readNeeds)
    }

    func testTheThinSampleHasOnlyThePulse() throws {
        let p = try committed("thin")
        XCTAssertNotNil(p.pulse)
        XCTAssertNil(p.pulse?.stateWords, "three meetings are no rhythm")
        var empty = PersonPageData(person: p.person, name: p.name, first: p.first, showsRead: true)
        empty.pulse = p.pulse
        XCTAssertEqual(p, empty)
    }

    func testTheSampleUnderTheBarSaysHowFarItIs() throws {
        let p = try committed("under-the-bar")
        XCTAssertEqual(p.readNeeds, "Mossad needs more calls with Sam for a read: 3 of 5")
        XCTAssertNil(p.read)
        XCTAssertNil(p.archetype)
        XCTAssertNotNil(p.talk)
        XCTAssertNotNil(p.pulse)
    }

    func testTheSampleWithOneTileHasNoKryptonite() throws {
        let p = try committed("one-tile")
        let archetype = try XCTUnwrap(p.archetype)
        XCTAssertFalse(archetype.superpower.isEmpty)
        XCTAssertEqual(archetype.kryptonite, "")
        XCTAssertNotNil(p.read)
    }

    func testTheCommittedSamplesAreTheOnesTheWorldGives() throws {
        for (name, page) in try samples() {
            XCTAssertEqual(try committed(name), page, "\(name).json is old: write the samples again with MOSSAD_PERSON_PAGE_SAMPLES")
        }
    }

    func testTheMadeUpDataFolderHasThePersonOfTheSamples() throws {
        let voices = try XCTUnwrap(VoiceLibrary.peek(in: Self.folder.appendingPathComponent("root/Voices")), "voices.json does not read")
        XCTAssertEqual(voices.filter(\.isOwner).map(\.name), [PersonPageWorld.owner])
        XCTAssertTrue(voices.allSatisfy(\.embeddings.isEmpty), "no fingerprint in a made-up folder")
        for name in ["full", "thin", "under-the-bar", "one-tile"] {
            let page = try committed(name)
            XCTAssertTrue(voices.contains { $0.name == page.name && !$0.isOwner }, "the preview opens the page by this name")
        }
    }

    // MARK: The file form

    func testASampleReadOnItsOwnDayIsThePage() throws {
        let page = try XCTUnwrap(try samples()["full"])
        XCTAssertEqual(PersonPageData.sample(try PersonPageData.sampleFile(page, made: now), now: now), page)
        XCTAssertNil(PersonPageData.sample(Data("nope".utf8), now: now))
    }

    func testASampleReadLaterMovesEveryDateByWholeWeeks() throws {
        let page = try XCTUnwrap(try samples()["full"])
        let data = try PersonPageData.sampleFile(page, made: now)
        let weeks3: TimeInterval = 21 * 86_400
        let later = try XCTUnwrap(PersonPageData.sample(data, now: now.addingTimeInterval(weeks3 + 2 * 86_400 + 600)))
        XCTAssertEqual(later.pulse?.weekStarts, page.pulse?.weekStarts.map { $0.addingTimeInterval(weeks3) }, "a week still starts on its day")
        XCTAssertEqual(later.pulse?.firstMet, page.pulse?.firstMet?.addingTimeInterval(weeks3))
        XCTAssertEqual(later.read?.updated, page.read?.updated.addingTimeInterval(weeks3))
        XCTAssertEqual(later.smallTalk.map(\.date), page.smallTalk.map { $0.date.addingTimeInterval(weeks3) })
        XCTAssertEqual(later.headlineDetail?.proofs.map(\.day), page.headlineDetail?.proofs.map { $0.day.addingTimeInterval(weeks3) })
        XCTAssertEqual(later.read?.headline, page.read?.headline)
        XCTAssertEqual(later.pulse?.weeks, page.pulse?.weeks)
        let earlier = try XCTUnwrap(PersonPageData.sample(data, now: now.addingTimeInterval(-86_400)))
        XCTAssertEqual(earlier.pulse?.weekStarts, page.pulse?.weekStarts.map { $0.addingTimeInterval(-7 * 86_400) },
                       "a clock before the file's day moves the page back, so nothing of it is still to come")
        XCTAssertEqual(earlier.read?.updated, page.read?.updated.addingTimeInterval(-7 * 86_400))
    }
}
