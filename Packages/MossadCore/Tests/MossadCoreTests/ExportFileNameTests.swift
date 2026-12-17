import XCTest
@testable import MossadCore

final class ExportFileNameTests: XCTestCase {
    func testCharactersAFileNameCannotHoldBecomeOneSpace() {
        XCTAssertEqual(ExportFileName.clean("A/B: C\\D"), "A B C D")
        XCTAssertEqual(ExportFileName.clean("Line\none\u{0}two\ttab"), "Line one two tab")
        XCTAssertEqual(ExportFileName.clean("  Sam Carter - Profile  "), "Sam Carter - Profile")
    }

    func testANameIsAtMost120Characters() {
        let name = ExportFileName.clean(String(repeating: "a", count: 300))
        XCTAssertEqual(name.count, 120)
        let spaced = ExportFileName.clean(String(repeating: "a", count: 119) + " bcd")
        XCTAssertEqual(spaced, String(repeating: "a", count: 119))
    }

    func testEmojiAndChineseStay() {
        XCTAssertEqual(ExportFileName.clean("2026-12-12 周会 🚀"), "2026-12-12 周会 🚀")
    }

    func testAnEmptyNameIsExport() {
        XCTAssertEqual(ExportFileName.clean(""), "Export")
        XCTAssertEqual(ExportFileName.clean(" /:\\ "), "Export")
    }

    func testALongTitleKeepsItsSuffix() {
        let title = String(repeating: "Quarterly review ", count: 20)
        let name = ExportFileName.make(title, suffix: "Transcript")
        XCTAssertTrue(name.hasSuffix(" - Transcript"), name)
        XCTAssertLessThanOrEqual(name.count, 120)
        XCTAssertEqual(ExportFileName.make("Weekly sync", suffix: "Analytics"), "Weekly sync - Analytics")
        XCTAssertEqual(ExportFileName.make("Weekly sync"), "Weekly sync")
        XCTAssertEqual(ExportFileName.make("", suffix: "Profile"), "Export - Profile")
    }

    func testANameIsAtMost200BytesOnACharacterBoundary() {
        let name = ExportFileName.make(String(repeating: "周", count: 90), suffix: "Transcript")
        XCTAssertLessThanOrEqual(name.utf8.count, 200)
        XCTAssertTrue(name.hasSuffix(" - Transcript"))
        let emoji = ExportFileName.clean(String(repeating: "👩‍👩‍👧", count: 130))
        XCTAssertLessThanOrEqual(emoji.utf8.count, 200)
        XCTAssertTrue(emoji.allSatisfy { $0 == "👩‍👩‍👧" })
    }
}
