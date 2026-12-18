import XCTest
@testable import MossadCore

/// The first name a page says: the given name of a written name, never the first word.
final class PersonFirstNameTests: XCTestCase {
    func testTheGivenNameOfEachWrittenForm() {
        let table: [(String, String)] = [
            ("Sam", "Sam"),
            ("Sam Carter", "Sam"),
            ("Carter, Sam", "Sam"),
            ("CARTER Sam", "Sam"),
            ("Sam CARTER", "Sam"),
            ("Carter, Sam Allen", "Sam"),
            ("Carter, Sam, PhD", "Sam"),
            ("Dr. Sam Carter", "Sam"),
            ("Carter, Dr. Sam", "Sam"),
            ("Zoë Carter-Reed", "Zoë"),
            ("Mary-Ann Carter", "Mary-Ann"),
            ("Carter, Sam (Northwind)", "Sam"),
            ("  Sam   Carter ", "Sam"),
            ("SAM CARTER", "SAM"),
        ]
        for (written, first) in table {
            XCTAssertEqual(PersonNames.first(written), first, written)
        }
    }

    func testWhatIsNoNameStaysWhole() {
        XCTAssertEqual(PersonNames.first("sam@example.com"), "sam@example.com")
        XCTAssertEqual(PersonNames.first("Speaker C"), "Speaker C")
        XCTAssertEqual(PersonNames.first(""), "")
        XCTAssertEqual(PersonNames.first("  "), "")
    }

    func testTheLinesOfThePhaseOneCallersSayTheGivenName() {
        let bar = PersonReadBar(calls: 3, days: 3, talkSeconds: 600)
        XCTAssertEqual(PersonReadStatus.of(first: PersonNames.first("Carter, Sam"), bar: bar, brief: nil).line,
                       "Mossad needs more calls with Sam for a read: 3 of 5")
        XCTAssertEqual(SmallTalkExtractor.sentence("P1 goes to Italy in January.", handle: "P1", name: "Carter, Sam"), "Sam goes to Italy in January.")
        XCTAssertEqual(PersonaArchetypeWriter.handled("Carter, Sam checks the numbers. Sam asks for time.", name: "Carter, Sam"),
                       "P1 checks the numbers. P1 asks for time.")
    }
}
