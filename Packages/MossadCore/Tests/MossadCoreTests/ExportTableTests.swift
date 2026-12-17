import XCTest
@testable import MossadCore

final class ExportTableTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func csv(_ table: ExportTable) -> String {
        String(decoding: CSVWriter.data(table, timeZone: utc), as: UTF8.self)
    }

    func testByteOrderMarkAndLineEnds() {
        let table = ExportTable(columns: [ExportColumn("Title"), ExportColumn("Minutes", trailing: true)],
                                rows: [[.text("Weekly sync"), .number(30, decimals: 0)]])
        let data = CSVWriter.data(table, timeZone: utc)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(csv(table), "\u{FEFF}Title,Minutes\r\nWeekly sync,30\r\n")
    }

    func testQuotesAFieldWithACommaAQuoteOrALineEnd() {
        XCTAssertEqual(CSVWriter.field(.text("a, b"), timeZone: utc), "\"a, b\"")
        XCTAssertEqual(CSVWriter.field(.text("say \"hi\""), timeZone: utc), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CSVWriter.field(.text("one\ntwo"), timeZone: utc), "\"one\ntwo\"")
        XCTAssertEqual(CSVWriter.field(.text("one\r\ntwo"), timeZone: utc), "\"one\r\ntwo\"")
        XCTAssertEqual(CSVWriter.field(.text("plain"), timeZone: utc), "plain")
    }

    func testATextThatCouldBeAFormulaIsGuarded() {
        for start in ["=", "+", "-", "@", "\t", "\r"] {
            let field = CSVWriter.field(.text(start + "SUM(A1)"), timeZone: utc)
            XCTAssertTrue(field.hasPrefix("'") || field.hasPrefix("\"'"), "\(start.debugDescription) gave \(field)")
        }
        XCTAssertEqual(CSVWriter.field(.text("=1+1"), timeZone: utc), "'=1+1")
        XCTAssertEqual(CSVWriter.field(.text("@Sam Carter"), timeZone: utc), "'@Sam Carter")
        XCTAssertEqual(CSVWriter.field(.number(-3, decimals: 0), timeZone: utc), "-3")
    }

    func testAFormulaBehindACombiningMarkOrAJoinerOrALineEndIsGuarded() {
        // Swift reads "=" with a combining mark, and CR LF, as one character that is neither "=" nor "\r".
        for text in ["=\u{301}SUM(A1)", "=\u{200D}SUM(A1)", "\r\n=SUM(A1)", "+\u{20E3}1"] {
            let field = CSVWriter.field(.text(text), timeZone: utc)
            XCTAssertTrue(field.hasPrefix("'") || field.hasPrefix("\"'"), "\(text.debugDescription) gave \(field.debugDescription)")
        }
    }

    func testNumbersHaveAPointAndNoGrouping() {
        XCTAssertEqual(CSVWriter.field(.number(1234.5, decimals: 1), timeZone: utc), "1234.5")
        XCTAssertEqual(CSVWriter.field(.number(1234567, decimals: 0), timeZone: utc), "1234567")
        XCTAssertEqual(CSVWriter.field(.number(0.25, decimals: 2), timeZone: utc), "0.25")
        XCTAssertEqual(CSVWriter.field(.number(.nan, decimals: 0), timeZone: utc), "")
    }

    func testDatesInTheTimeZone() {
        // 2026-12-12 22:05 UTC is the next day in Tokyo.
        let date = Date(timeIntervalSince1970: 1_797_113_100)
        XCTAssertEqual(CSVWriter.field(.date(date), timeZone: utc), "2026-12-12")
        XCTAssertEqual(CSVWriter.field(.dateTime(date), timeZone: utc), "2026-12-12 22:05")
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(CSVWriter.field(.date(date), timeZone: tokyo), "2026-12-13")
        XCTAssertEqual(CSVWriter.field(.dateTime(date), timeZone: tokyo), "2026-12-13 07:05")
    }

    func testAnUnknownValueIsAnEmptyCell() {
        XCTAssertEqual(CSVWriter.field(.empty, timeZone: utc), "")
    }

    func testAShortRowIsPadded() {
        let table = ExportTable(columns: [ExportColumn("A"), ExportColumn("B"), ExportColumn("C")], rows: [[.text("x")]])
        XCTAssertEqual(csv(table), "\u{FEFF}A,B,C\r\nx,,\r\n")
    }

    func testACellAsAPDFShowsIt() {
        let us = Locale(identifier: "en_US")
        let date = Date(timeIntervalSince1970: 1_797_113_100)
        XCTAssertEqual(ExportCell.number(1204, decimals: 0).shown(locale: us, timeZone: utc), "1,204")
        XCTAssertEqual(ExportCell.number(12.5, decimals: 1).shown(locale: us, timeZone: utc), "12.5")
        XCTAssertEqual(ExportCell.date(date).shown(locale: us, timeZone: utc), "Dec 12, 2026")
        let shown = ExportCell.dateTime(date).shown(locale: us, timeZone: utc)
        XCTAssertTrue(shown.hasPrefix("Dec 12, 2026"), shown)
        XCTAssertTrue(shown.contains("10:05"), shown)
        XCTAssertEqual(ExportCell.empty.shown(locale: us, timeZone: utc), "")
        XCTAssertEqual(ExportCell.text("=x").shown(locale: us, timeZone: utc), "=x")
    }

    func testABarFractionIsClamped() {
        XCTAssertEqual(ExportBar("A", value: "x", fraction: 1.7).fraction, 1)
        XCTAssertEqual(ExportBar("A", value: "x", fraction: -0.2).fraction, 0)
    }

    func testAllTextIsInReadingOrder() {
        let doc = ExportDocument(
            eyebrow: "Person profile", title: "Sam Carter", subtitle: ["Engineer"], monogram: "SC",
            tiles: [ExportTile("14", "Meetings", note: "spoke in 12")],
            blocks: [.section("Next time"), .list([ExportItem("Budget", detail: "from Nov 12", trailing: "open")], .check),
                     .card(title: "How to present", blocks: [.text("Lead with numbers", .body)]),
                     .transcript([ExportLine(time: "0:01", speaker: "Sam Carter", text: "Hi"),
                                  ExportLine(time: "0:02", speaker: "Sam Carter", text: "Again"),
                                  ExportLine(time: "0:03", speaker: "Avery Webb", text: "Hello", isOwner: true)]),
                     .table(ExportTable(columns: [ExportColumn("Title")], rows: [[.text("Sync")]])),
                     .pageBreak],
            footer: "Sam Carter · Exported Dec 17, 2026")
        XCTAssertEqual(doc.allText, ["SC", "Person profile", "Sam Carter", "Engineer", "14", "Meetings", "spoke in 12",
                                     "Next time", "Budget", "from Nov 12", "open", "How to present", "Lead with numbers",
                                     "0:01", "Sam Carter", "Hi", "0:02", "Again", "0:03", "Avery Webb", "Hello",
                                     "Title", "Sync", "Sam Carter · Exported Dec 17, 2026"])
    }

    func testAResultGivesItsBytes() {
        let table = ExportResult(name: "Tasks 2026-12-17", content: .table(ExportTable(columns: [ExportColumn("Item")], rows: [[.text("Send the deck")]])))
        XCTAssertEqual(table.count.rows, 1)
        XCTAssertTrue(String(decoding: table.data(), as: UTF8.self).contains("Send the deck"))

        let document = ExportResult(name: "Sam Carter - Profile", content: .document(ExportDocument(
            eyebrow: "Person profile", title: "Sam Carter", blocks: [.text("Lead with numbers", .body)], footer: "Sam Carter · Exported Dec 17, 2026")))
        let pdf = document.data(page: .letter)
        XCTAssertEqual(PDFComposer.pageCount(pdf), 1)
        XCTAssertTrue(pdfText(pdf).contains("Lead with numbers"))
        XCTAssertEqual(ExportPage.standard(for: Locale(identifier: "en_US")), .letter)
        XCTAssertEqual(ExportPage.standard(for: Locale(identifier: "de_DE")), .a4)
    }
}
