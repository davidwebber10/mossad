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
        let emoji = ExportFileName.clean(String(repeating: "👩‍👩‍👧", count: 130))
        XCTAssertEqual(emoji.count, 120)
        XCTAssertTrue(emoji.allSatisfy { $0 == "👩‍👩‍👧" })
    }

    func testAnEmptyNameIsExport() {
        XCTAssertEqual(ExportFileName.clean(""), "Export")
        XCTAssertEqual(ExportFileName.clean(" /:\\ "), "Export")
    }
}
