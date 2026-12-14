import AVFoundation
import XCTest
@testable import MossadCore

/// The filter for sensitive numbers in the steps after a call: nothing with the number is saved, sent, or heard.
final class SensitivePipelineTests: XCTestCase {
    var paths: Paths!
    let transcriber = FakeTranscriber()
    let summarizer = FakeSummarizer()
    let reader = FakeScreenReader()
    var library: VoiceLibrary!
    let start = localDate(2026, 10, 20, 14, 30)

    override func setUp() {
        paths = Paths(root: tempDirectory())
        try! paths.ensureDirectories()
        library = VoiceLibrary(directory: paths.voices)
        transcriber.result = [
            .me: [line(.me, at: 2, "Fine, 41111111"), line(.me, at: 8, "11111111 thanks")],
            .them: [line(.them, at: 15, "Got it, it leaves Friday.")],
        ]
    }

    override func tearDown() { try? FileManager.default.removeItem(at: paths.root) }

    /// A word each second, half a second long.
    private func line(_ track: Track, at start: TimeInterval, _ text: String) -> Utterance {
        let words = text.split(separator: " ").enumerated().map { Word(text: String($1), start: start + Double($0), end: start + Double($0) + 0.5) }
        return Utterance(track: track, speakerLabel: "A", start: start, end: words.last!.end, text: text, words: words)
    }

    private func makeCall(_ id: String = "a") throws -> URL {
        let dir = paths.callDirectory(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeSegments(dir.appendingPathComponent("me.caf"), total: 30, [(0, 30, 200)])
        try writeSegments(dir.appendingPathComponent("them.caf"), total: 30, [(0, 30, 400)])
        try CallRecord(id: id, platform: .meet, bundleID: "com.google.Chrome", start: start, end: start.addingTimeInterval(1800), status: .recorded).save(to: dir)
        return dir
    }

    private func pipeline(hides: Bool = true) -> Pipeline {
        let later = start.addingTimeInterval(7200)
        return Pipeline(paths: paths, transcriber: transcriber, library: library, embeddings: ToneEmbeddingProvider(), calendar: FakeCalendar(),
                        summarizer: summarizer, notify: { _ in }, now: { later }, ownerName: "Avery Lane", hidesNumbers: hides,
                        screenStep: ScreenStep(reader: reader))
    }

    /// The loudest sample of a part of a file.
    private func peak(_ url: URL, _ from: TimeInterval, _ to: TimeInterval) throws -> Float {
        let file = try AVAudioFile(forReading: url), rate = file.processingFormat.sampleRate
        file.framePosition = AVAudioFramePosition(from * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount((to - from) * rate)))
        try file.read(into: buffer, frameCount: buffer.frameCapacity)
        return (0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData![0][$0]) }.max() ?? 0
    }

    private func texts(in dir: URL) throws -> String {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: paths.root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return files.filter { ["json", "md", "jsonl"].contains($0.pathExtension) }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }

    func testTheNumberIsInNoFileAndNotInWhatGoesToTheSummary() async throws {
        let dir = try makeCall()
        await pipeline().process("a")
        let r = try CallRecord.load(from: dir)
        XCTAssertEqual(r.status, .written)
        XCTAssertEqual(r.utterances.map(\.text), ["Fine, [card number]", "[card number] thanks", "Got it, it leaves Friday."])
        XCTAssertTrue(summarizer.lastTranscript.contains("[card number]"))
        let all = try texts(in: dir) + summarizer.lastTranscript
        XCTAssertFalse(all.contains("41111111")); XCTAssertFalse(all.contains("11111111"))
    }

    func testTheNumberIsSilentInBothTracksAndInTheRecording() async throws {
        let dir = try makeCall()
        await pipeline().process("a")
        for name in ["me.caf", "them.caf"] {
            let url = dir.appendingPathComponent(name)
            XCTAssertEqual(try peak(url, 3, 3.5), 0, name)
            XCTAssertEqual(try peak(url, 8, 8.5), 0, name)
            XCTAssertGreaterThan(try peak(url, 5, 7), 0.4, "only the number goes: \(name)")
            XCTAssertGreaterThan(try peak(url, 2, 2.5), 0.4, name)
        }
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
        XCTAssertGreaterThan(try peak(Recording.url(in: dir), 5, 7), 0.4)
    }

    func testOffChangesNothing() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        XCTAssertEqual(try CallRecord.load(from: dir).utterances.first?.text, "Fine, 41111111")
        XCTAssertGreaterThan(try peak(dir.appendingPathComponent("me.caf"), 3, 3.5), 0.4)
    }

    /// One track can wait a day for the other. What is saved in the meantime must not hold the number.
    func testATrackSavedAloneHasNoNumber() async throws {
        let dir = try makeCall()
        transcriber.failingTracks = [.them]
        await pipeline().process("a")
        let r = try CallRecord.load(from: dir)
        XCTAssertNotEqual(r.status, .written)
        XCTAssertEqual(r.meUtterances?.map(\.text), ["Fine, [card number]", "[card number] thanks"])
        XCTAssertFalse(try texts(in: dir).contains("1111111"))
        XCTAssertEqual(try peak(dir.appendingPathComponent("me.caf"), 3, 3.5), 0)
    }

    /// The code of a card is said by the one and heard on the other track, whose transcript comes later.
    func testTheTracksAreReadTogether() async throws {
        let dir = try makeCall()
        transcriber.result[.them] = [line(.them, at: 15, "So it is 123 right")]
        await pipeline().process("a")
        XCTAssertEqual(try CallRecord.load(from: dir).utterances.last?.text, "So it is [security code] right")
        XCTAssertEqual(try peak(dir.appendingPathComponent("me.caf"), 18.1, 18.4), 0)
    }

    /// When the number cannot be silenced the call waits: a note that says "[card number]" over audio that still
    /// says the number would be a false promise.
    func testACallWhoseAudioCannotBeSilencedIsNotWritten() async throws {
        let dir = try makeCall()
        let me = dir.appendingPathComponent("me.caf")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: me.path)
        await pipeline().process("a")
        var r = try CallRecord.load(from: dir)
        XCTAssertNotEqual(r.status, .written)
        XCTAssertFalse(try texts(in: dir).contains("1111111"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: me.path)
        await pipeline().retry("a")
        r = try CallRecord.load(from: dir)
        XCTAssertEqual(r.status, .written)
        XCTAssertEqual(try peak(me, 3, 3.5), 0)
    }

    /// "Transcribe again" on a meeting from before the filter: the recording made then still has the number.
    func testTranscribeAgainMakesTheRecordingNew() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        XCTAssertGreaterThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.4)
        let done = await pipeline().transcribeAgain("a", speakers: nil)
        XCTAssertTrue(done)
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
    }

    /// The copy for Undo is a file too, and Undo puts it back into the note.
    func testTheCopyForUndoAndTheUndoHaveNoNumber() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        var r = try CallRecord.load(from: dir)
        r.summary = "The card is 4111 1111 1111 1111."
        try r.save(to: dir)
        let p = pipeline()
        _ = await p.transcribeAgain("a", speakers: nil)
        XCTAssertTrue(Pipeline.hasPreviousTranscript(dir))
        XCTAssertFalse(try texts(in: dir).contains("1111"))
        let back = await p.restorePreviousTranscript("a")
        XCTAssertTrue(back)
        XCTAssertFalse(try texts(in: dir).contains("1111"))
        XCTAssertEqual(try CallRecord.load(from: dir).summary, "The card is [card number].")
    }

    /// Undo brings back a transcript whose labels the new run did not find: the audio must go silent there too.
    func testUndoSilencesTheNumbersOfTheTranscriptItBringsBack() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        XCTAssertGreaterThan(try peak(dir.appendingPathComponent("me.caf"), 3, 3.5), 0.4)
        let p = pipeline()
        transcriber.result[.me] = [line(.me, at: 2, "Fine, four one one"), line(.me, at: 8, "and so on thanks")]
        _ = await p.transcribeAgain("a", speakers: nil)
        XCTAssertGreaterThan(try peak(dir.appendingPathComponent("me.caf"), 3, 3.5), 0.4, "the new run found no number")
        let back = await p.restorePreviousTranscript("a")
        XCTAssertTrue(back)
        XCTAssertEqual(try CallRecord.load(from: dir).meUtterances?.first?.text, "Fine, [card number]")
        for name in ["me.caf", "them.caf"] { XCTAssertEqual(try peak(dir.appendingPathComponent(name), 3, 3.5), 0, name) }
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
        XCTAssertGreaterThan(try peak(Recording.url(in: dir), 5, 7), 0.4)
    }

    /// The backup has the recording with the number: the record gives it up, so the new recording goes up in its place.
    func testABackedUpRecordingIsMadeNewAndSentAgain() async throws {
        let dir = try makeCall()
        let first = pipeline(hides: false)
        await first.process("a")
        let object = ArchivedObject(key: "a.m4a", kind: .bucket)
        await first.setArchived(callID: "a", object, size: 1234)
        _ = await pipeline().transcribeAgain("a", speakers: nil)
        let r = try CallRecord.load(from: dir)
        XCTAssertEqual(r.status, .written)
        XCTAssertNil(r.cloudKey)
        XCTAssertNil(r.cloudSize)
        XCTAssertEqual(r.cloudLeftovers, [object])
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
    }

    /// The tracks of a joined meeting can be silent for a part that only the recording has: only the number goes.
    func testTheRecordingKeepsWhatOnlyItHas() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        let length = try AVAudioFile(forReading: Recording.url(in: dir)).length
        for track in ["me.caf", "them.caf"] {
            try FileManager.default.removeItem(at: dir.appendingPathComponent(track))
            try writeSegments(dir.appendingPathComponent(track), total: 30, [(0, 18, 200)])
        }
        _ = await pipeline().transcribeAgain("a", speakers: nil)
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
        XCTAssertGreaterThan(try peak(Recording.url(in: dir), 20, 21), 0.8, "the part that the tracks do not have")
        XCTAssertEqual(Double(try AVAudioFile(forReading: Recording.url(in: dir)).length), Double(length), accuracy: 3200)
    }

    /// A recording that cannot be written again (a full disk) is tried again: the note must not say that it is done.
    func testARecordingThatCannotBeSilencedIsTriedAgain() async throws {
        let dir = try makeCall()
        await pipeline(hides: false).process("a")
        // A folder in the way of the new file.
        let temp = dir.appendingPathComponent("recording.partial.m4a")
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("x"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: temp.path)
        _ = await pipeline().transcribeAgain("a", speakers: nil)
        XCTAssertNotEqual(try CallRecord.load(from: dir).status, .written)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
        await pipeline().retry("a")
        XCTAssertEqual(try CallRecord.load(from: dir).status, .written)
        XCTAssertLessThan(try peak(Recording.url(in: dir), 3.1, 3.4), 0.02)
    }

    /// The tracks of a joined meeting can be silent for a part whose sound is only in the backup.
    func testAJoinedMeetingKeepsItsOnlyBackup() async throws {
        let dir = try makeCall()
        let first = pipeline(hides: false)
        await first.process("a")
        let object = ArchivedObject(key: "a.m4a", kind: .bucket)
        await first.setArchived(callID: "a", object, size: 1234)
        var r = try CallRecord.load(from: dir)
        r.parts = [CallPart(start: r.start, end: r.end, offset: 0)]
        try r.save(to: dir)
        try FileManager.default.removeItem(at: Recording.url(in: dir))
        _ = await pipeline().transcribeAgain("a", speakers: nil)
        XCTAssertEqual(try CallRecord.load(from: dir).archived, object)
    }

    func testUndoKeepsTheBackupOfNow() async throws {
        let dir = try makeCall()
        let first = pipeline(hides: false)
        await first.process("a")
        await first.setArchived(callID: "a", ArchivedObject(key: "old.m4a", kind: .bucket), size: 1234)
        let p = pipeline()
        _ = await p.transcribeAgain("a", speakers: nil)
        let new = ArchivedObject(key: "new.m4a", kind: .bucket)
        await p.setArchived(callID: "a", new, size: 99, sha256: "h")
        let back = await p.restorePreviousTranscript("a")
        XCTAssertTrue(back)
        let r = try CallRecord.load(from: dir)
        XCTAssertEqual(r.archived, new)
        XCTAssertEqual(r.cloudSize, 99)
        XCTAssertEqual(r.cloudHash, "h")
        XCTAssertEqual(r.cloudLeftovers?.map(\.key), ["old.m4a"])
    }

    func testAnOldRecordLosesItsNumbersEverywhere() {
        var r = CallRecord(id: "a", platform: .meet, bundleID: "", start: start, end: start, status: .written)
        let card = "4111 1111 1111 1111"
        r.meUtterances = [line(.me, at: 5, "123 right")]
        r.themUtterances = [line(.them, at: 0, card)]
        r.headline = "Sam read " + card
        r.generatedTitle = "Card " + card
        r.gemini = GeminiNotesRef(docID: "d", title: "Notes", url: nil, eventID: nil, imported: start, notes: card)
        r.screens = [SharedScreen(offset: 1, file: "f", text: card)]
        XCTAssertTrue(r.hideNumbers())
        XCTAssertEqual(r.meUtterances?.map(\.text), ["[security code] right"])
        XCTAssertEqual(r.themUtterances?.map(\.text), ["[card number]"])
        XCTAssertEqual([r.headline, r.generatedTitle, r.gemini?.notes, r.screens?[0].text],
                       ["Sam read [card number]", "Card [card number]", "[card number]", "[card number]"])
        XCTAssertFalse(r.hideNumbers())
    }

    func testGeminiNotesAreFiltered() async throws {
        var r = CallRecord(id: "g", platform: .meet, bundleID: "", start: start, end: start.addingTimeInterval(1800), status: .identified)
        r.source = CallRecord.geminiNotesSource
        r.gemini = GeminiNotesRef(docID: "d", title: "Notes", url: nil, eventID: nil, imported: start, notes: "Card: 4111 1111 1111 1111.")
        r.utterances = [Utterance(track: .them, speakerLabel: "A", start: 0, end: 5, text: "It is 4111 1111 1111 1111.")]
        let made = await pipeline().importNotes(r)
        XCTAssertTrue(made)
        let saved = try CallRecord.load(from: paths.callDirectory("g"))
        XCTAssertEqual(saved.utterances.first?.text, "It is [card number].")
        XCTAssertEqual(saved.gemini?.notes, "Card: [card number].")
    }

    // MARK: Screens

    private func addFrame(_ dir: URL, _ text: String) throws -> URL {
        let file = FrameIndex.fileName(offset: 12)
        var index = FrameIndex()
        index.insert(FrameIndex.Frame(offset: 12, file: file, window: "w"))
        try FileManager.default.createDirectory(at: FrameIndex.folder(in: dir), withIntermediateDirectories: true)
        let url = FrameIndex.folder(in: dir).appendingPathComponent(file)
        XCTAssertTrue(FrameImage.writeHEIC(try picture(), to: url))
        try index.save(to: dir)
        reader.texts[file] = text
        return url
    }

    private func picture() throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        return try XCTUnwrap(c.makeImage())
    }

    /// The brightness of a point, from the top left.
    private func light(_ url: URL, _ x: Double, _ y: Double) throws -> Int {
        let image = try XCTUnwrap(FrameImage.thumbnail(at: url, longEdge: 400))
        var pixel = [UInt8](repeating: 0, count: 4)
        let c = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let w = Double(image.width), h = Double(image.height)
        c.draw(image, in: CGRect(x: -x * w, y: -(1 - y) * h, width: w, height: h))
        return Int(pixel[0])
    }

    func testANumberOnAScreenIsHiddenInTheTextTheWordsAndThePicture() async throws {
        let dir = try makeCall()
        let url = try addFrame(dir, "Pay for the plan of the whole team before the end of the month\nCard 4111 1111 1111 1111")
        reader.words = [ScreenWord(text: "Card", x: 0.1, y: 0.5, width: 0.1, height: 0.1)]
            + (0..<4).map { ScreenWord(text: $0 == 0 ? "4111" : "1111", x: 0.3 + Double($0) * 0.1, y: 0.5, width: 0.08, height: 0.1) }
        await pipeline().process("a")
        XCTAssertEqual(try CallRecord.load(from: dir).screens?.first?.text, "Pay for the plan of the whole team before the end of the month\nCard [card number]")
        let frame = try XCTUnwrap(FrameIndex.load(from: dir)?.frames.first)
        XCTAssertEqual(frame.words?.map(\.text), ["Card"])
        XCTAssertLessThan(try light(url, 0.34, 0.55), 40)
        XCTAssertLessThan(try light(url, 0.64, 0.55), 40)
        XCTAssertGreaterThan(try light(url, 0.15, 0.55), 220, "the other words stay")
    }

    /// Screens that were read before the filter: the next run covers them too.
    func testAScreenThatWasReadBeforeIsHiddenToo() async throws {
        let dir = try makeCall()
        let url = try addFrame(dir, "Pay for the plan of the whole team before the end of the month\nCard 4111 1111 1111 1111")
        reader.words = (0..<4).map { ScreenWord(text: $0 == 0 ? "4111" : "1111", x: 0.3 + Double($0) * 0.1, y: 0.5, width: 0.08, height: 0.1) }
        await pipeline(hides: false).process("a")
        XCTAssertGreaterThan(try light(url, 0.34, 0.55), 220)
        _ = await pipeline().transcribeAgain("a", speakers: nil)
        XCTAssertLessThan(try light(url, 0.34, 0.55), 40)
        XCTAssertFalse(try texts(in: dir).contains("1111"))
    }

    func testAPictureWhoseNumberCannotBeFoundGoes() async throws {
        let dir = try makeCall()
        let url = try addFrame(dir, "Pay for the plan of the whole team before the end of the month\nCard 4111 1111 1111 1111")
        reader.words = [ScreenWord(text: "Card", x: 0.1, y: 0.5, width: 0.1, height: 0.1)]
        await pipeline().process("a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(FrameIndex.load(from: dir)?.frames.count, 0)
    }
}
