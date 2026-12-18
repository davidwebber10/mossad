import CoreGraphics
import Foundation
import XCTest
@testable import MossadCore

final class PDFComposerTests: XCTestCase {
    private let footer = "Sam Carter · Exported Dec 17, 2026"

    private func document(_ blocks: [ExportBlock], title: String = "Sam Carter") -> ExportDocument {
        ExportDocument(eyebrow: "Person profile", title: title, blocks: blocks, footer: footer)
    }

    /// Text as PDFKit reads it and as the document holds it, compared with no case and no spaces: labels are drawn in
    /// capitals and long text is broken into lines.
    private func squeezed(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    private func paragraph(_ words: Int, seed: Int = 0) -> String {
        let pool = ["budget", "review", "launch", "the", "plan", "numbers", "quarter", "team", "a", "customer", "ship", "notes"]
        return (0..<words).map { pool[($0 + seed) % pool.count] }.joined(separator: " ")
    }

    // MARK: Text

    func testEveryTextOfTheSampleIsInThePDFInOrder() {
        let sample = Self.allBlocks()
        let text = squeezed(pdfText(PDFComposer.data(sample, page: .letter)))
        for string in sample.allText {
            XCTAssertTrue(text.contains(squeezed(string)), "missing: \(string)")
        }
        // PDFKit reads by position; the order a reader copies is the order the text is drawn in.
        let layout = PDFComposer.layout(sample, page: .letter)
        let marks = layout.pages.flatMap(\.marks)
        for (index, block) in sample.blocks.enumerated() {
            let drawn = squeezed(marks.filter { $0.block == index }.compactMap(\.text).joined())
            var cursor = drawn.startIndex
            for string in block.allText where !squeezed(string).isEmpty {
                guard let found = drawn.range(of: squeezed(string), range: cursor..<drawn.endIndex) else {
                    XCTFail("block \(index) out of order: \(string)")
                    break
                }
                cursor = found.upperBound
            }
        }
    }

    func testTheMetadataIsOnlyTheTitle() {
        let data = PDFComposer.data(document([.text("Hello", .body)]), page: .letter)
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(raw.contains("Mossad"))
        let pdf = CGPDFDocument(CGDataProvider(data: data as CFData)!)!
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox).size, CGSize(width: 612, height: 792))
    }

    func testAnEmptyDocumentIsOnePageWithItsHeader() {
        let empty = ExportDocument(eyebrow: "Person profile", title: "Sam Carter", monogram: "SC", blocks: [], footer: footer)
        let data = PDFComposer.data(empty, page: .a4)
        XCTAssertEqual(PDFComposer.pageCount(data), 1)
        let text = squeezed(pdfText(data))
        XCTAssertTrue(text.contains("samcarter"))
        XCTAssertTrue(text.contains("personprofile"))
        XCTAssertTrue(text.contains("1/1"))
    }

    func testEveryBlockOnEmptyInputDrawsNothing() {
        let empty: [ExportBlock] = [.list([], .bullet), .list([], .check), .facts([]), .tiles([]), .tags([]), .bars([]), .charts([]),
                                    .transcript([]), .card(title: nil, blocks: []), .card(title: "The coach’s read", blocks: []),
                                    .table(ExportTable(columns: [], rows: [[.text("orphan")]])), .table(ExportTable(columns: [], rows: []))]
        let bare = squeezed(pdfText(PDFComposer.data(document([]), page: .a4)))
        for block in empty {
            let data = PDFComposer.data(document([block]), page: .a4)
            XCTAssertEqual(PDFComposer.pageCount(data), 1, "\(block)")
            XCTAssertEqual(squeezed(pdfText(data)), bare, "\(block)")
        }
        XCTAssertEqual(squeezed(pdfText(PDFComposer.data(document(empty), page: .a4))), bare)
    }

    // MARK: Pages

    func testManyParagraphsGiveManyPagesAndTheFooterSaysTheTotal() {
        let doc = document((0..<400).map { .text(paragraph(30, seed: $0), .body) })
        let layout = PDFComposer.layout(doc, page: .letter)
        let data = PDFComposer.data(doc, page: .letter)
        let total = PDFComposer.pageCount(data)
        XCTAssertGreaterThan(total, 10)
        XCTAssertEqual(layout.pages.count, total)
        XCTAssertTrue(layout.footers.last?.hasSuffix("\(total) / \(total)") == true)
        XCTAssertTrue(layout.footers.first?.hasSuffix("1 / \(total)") == true)
        XCTAssertTrue(pdfText(data).contains("\(total) / \(total)"))
    }

    func testNothingCrossesTheMargins() {
        let layout = PDFComposer.layout(Self.allBlocks(), page: .letter)
        for page in layout.pages {
            for mark in page.content {
                guard case .text(_, _, _, let baseline, _, _) = mark else { continue }
                XCTAssertGreaterThan(baseline, PDFStyle.marginTop)
                XCTAssertLessThanOrEqual(baseline, 792 - PDFStyle.marginBottom)
            }
        }
    }

    func testASectionLabelIsNeverLastOnAPage() {
        var blocks: [ExportBlock] = []
        for i in 0..<160 {
            blocks.append(.section("Section \(i)"))
            if i % 3 == 0 { blocks.append(.subsection("Part \(i)")) }
            blocks.append(.text(paragraph(12 + (i % 5) * 9, seed: i), .body))
        }
        let layout = PDFComposer.layout(document(blocks), page: .letter)
        XCTAssertGreaterThan(layout.pages.count, 5)
        for page in layout.pages.dropLast() {
            let last = page.content.last?.role
            XCTAssertNotEqual(last, .sectionLabel)
            XCTAssertNotEqual(last, .subsection)
        }
    }

    func testALineOfSecondaryTextOverBarsStaysWithThem() {
        // "Your talk share" over its bars: the line says what the bars are, so a page never ends between the two.
        let bars = ExportBlock.bars((0..<2).map { ExportBar("Row \($0)", value: "\($0)", fraction: 0.3) })
        var apart = 0, onTwoPages = 0
        for words in stride(from: 300, to: 1100, by: 2) {
            let blocks: [ExportBlock] = [.text(paragraph(words), .body), .text("Your talk share", .secondary), bars, .text("After", .body)]
            let layout = PDFComposer.layout(document(blocks), page: .letter)
            guard layout.pages.count > 1 else { continue }
            onTwoPages += 1
            let caption = layout.pages.firstIndex { $0.content.contains { $0.block == 1 } }
            let rows = layout.pages.firstIndex { $0.content.contains { $0.block == 2 } }
            if caption != rows { apart += 1 }
        }
        XCTAssertGreaterThan(onTwoPages, 0)
        XCTAssertEqual(apart, 0, "the line stood alone at a page's foot")
        // Secondary text that is followed by other text is a sentence of its own, and breaks as before.
        let plain = PDFComposer.layout(document([.text(paragraph(400), .body), .text("and 3 more", .secondary), .text(paragraph(300), .body)]), page: .letter)
        XCTAssertGreaterThan(plain.pages.count, 1)
    }

    /// Where a label and its bars land when the text over them grows line by line: the bars on each page, the page
    /// of the label, and the room under the last line before the label.
    private struct BarsOnPages {
        var rows: [Int]
        var label: Int?
        var layout: PDFLayout
        var pages: [Int] { rows.indices.filter { rows[$0] > 0 } }
        static let bottom = ExportPage.letter.size.height - PDFStyle.marginBottom
        static let quarter = (bottom - PDFStyle.marginTop) / 4

        /// The room from the lowest line of a page to its foot.
        func emptyUnder(_ page: Int, upTo block: Int) -> CGFloat {
            let lines = layout.pages[page].marks.compactMap { mark -> CGFloat? in
                if case .text(_, _, _, let baseline, _, let b) = mark, let b, b < block { return baseline }
                return nil
            }
            return Self.bottom - (lines.max() ?? PDFStyle.marginTop)
        }
    }

    private func barsOnPages(_ count: Int, words: Int, label: ExportBlock? = .subsection("Talk time by meeting")) -> BarsOnPages {
        let bars = ExportBlock.bars((0..<count).map { ExportBar("Meeting \($0), Jan \($0 + 1), 2027", value: "\(10 + $0) min", fraction: 0.3) })
        let blocks = [.text(paragraph(words), .body)] + (label.map { [$0] } ?? []) + [bars, .text("After", .body)]
        let layout = PDFComposer.layout(document(blocks), page: .letter)
        let at = blocks.count - 2
        return BarsOnPages(rows: layout.pages.map { page in page.content.filter { $0.block == at && $0.role == .trailing }.count },
                           label: label == nil ? nil : layout.pages.firstIndex { $0.content.contains { $0.block == 1 } }, layout: layout)
    }

    func testBarsMoveWholeOnlyWhenThatLeavesLittleOfThePageEmpty() {
        // "Talk time by meeting": eight bars under their label. They stay whole where they fit, and where moving them
        // costs less than a quarter of a page; else they go on to the next page, three or more on each side.
        var moved = 0, split = 0
        for words in stride(from: 300, to: 1100, by: 2) {
            let found = barsOnPages(8, words: words)
            guard let label = found.label, let first = found.pages.first else { return XCTFail("no bars") }
            XCTAssertEqual(label, first, "the label left its bars, with \(words) words")
            XCTAssertFalse(found.rows.contains { $0 == 1 || $0 == 2 }, "one or two bars alone, with \(words) words: \(found.rows)")
            if found.pages.count == 1 {
                // The bars went to a new page: the room they left is small.
                guard label > 0, found.layout.pages[label].content.first?.block == 1 else { continue }
                moved += 1
                XCTAssertLessThan(found.emptyUnder(label - 1, upTo: 1), BarsOnPages.quarter + 20, "with \(words) words")
            } else {
                split += 1
                XCTAssertEqual(found.pages.count, 2)
                XCTAssertGreaterThan(found.emptyUnder(label, upTo: 1), BarsOnPages.quarter - 20, "a split where a move cost little, with \(words) words")
                let head = found.layout.pages[label + 1].content.first
                XCTAssertEqual(head?.text, "Talk time by meeting, continued")
                XCTAssertEqual(head?.role, .subsection)
            }
        }
        XCTAssertGreaterThan(moved, 0)
        XCTAssertGreaterThan(split, 0)
    }

    func testFiveBarsOrFewerNeverSplit() {
        for count in [2, 5] {
            for words in stride(from: 300, to: 1100, by: 2) {
                let found = barsOnPages(count, words: words)
                XCTAssertEqual(found.pages.count, 1, "\(count) bars were cut, with \(words) words")
                XCTAssertEqual(found.label, found.pages.first)
            }
        }
    }

    func testALongListOfBarsGoesOnWithItsLabelAgain() {
        // Each later page starts with the label and ", continued", in the label's own style; with no label, with the bars.
        let labels: [(ExportBlock?, String?, PDFRole?)] = [(.subsection("Talk time by meeting"), "Talk time by meeting, continued", .subsection),
                                                           (.section("Often with"), "OFTEN WITH, CONTINUED", .sectionLabel),
                                                           (.text("Your talk share", .secondary), "Your talk share, continued", .secondary),
                                                           (nil, nil, nil)]
        for (label, words, role) in labels {
            let found = barsOnPages(60, words: 300, label: label)
            XCTAssertGreaterThan(found.pages.count, 1)
            XCTAssertFalse(found.rows.contains { $0 == 1 || $0 == 2 }, "one or two bars alone: \(found.rows)")
            for page in found.pages.dropFirst() {
                let head = found.layout.pages[page].content.first
                if let words {
                    XCTAssertEqual(head?.text, words)
                    XCTAssertEqual(head?.role, role)
                } else {
                    XCTAssertEqual(head?.role, .body, "the first bar's own label")
                }
            }
            // The label with ", continued" is on no page that its bars did not go on to.
            let again = found.layout.pages.indices.filter { i in found.layout.pages[i].content.contains { ($0.text ?? "").lowercased().hasSuffix(", continued") } }
            XCTAssertEqual(again, words == nil ? [] : Array(found.pages.dropFirst()))
        }
    }

    func testTextNeverLeavesOneLineAloneAtTheFootOrTheHead() {
        let blocks: [ExportBlock] = (0..<120).map { .text(paragraph(20 + ($0 * 7) % 90, seed: $0), .body) }
        let layout = PDFComposer.layout(document(blocks), page: .letter)
        var split = 0
        for index in blocks.indices {
            let counts = layout.pages.map { page in page.content.filter { $0.block == index }.count }.filter { $0 > 0 }
            guard counts.count > 1 else { continue }
            split += 1
            for count in counts { XCTAssertGreaterThanOrEqual(count, 2, "paragraph \(index) splits \(counts)") }
        }
        XCTAssertGreaterThan(split, 0)
    }

    func testRowsAreNeverLeftAloneAtTheFootOrTheHead() {
        let bars = ExportBlock.bars((0..<3).map { ExportBar("Row \($0)", value: "\($0)", fraction: 0.3) })
        let list = ExportBlock.list((0..<5).map { ExportItem("Item \($0)", detail: "detail") }, .bullet)
        for words in stride(from: 300, to: 520, by: 6) {
            let layout = PDFComposer.layout(document([.text(paragraph(words), .body), bars, list]), page: .letter)
            let barPages = layout.pages.filter { $0.content.contains { $0.block == 1 } }
            XCTAssertEqual(barPages.count, 1, "3 bars split after \(words) words")
            for page in layout.pages {
                let items = page.content.filter { $0.block == 2 && $0.role == .body }.count
                XCTAssertTrue(items == 0 || items >= 2 || layout.pages.count == 1, "one list row alone after \(words) words")
            }
        }
    }

    func testATrailingNoteSitsOnItsRowsFirstBaseline() {
        let layout = PDFComposer.layout(document([.list([ExportItem("Send the deck", detail: "Weekly sync", trailing: "Dec 15")], .number)]),
                                        page: .letter)
        func baseline(_ text: String) -> CGFloat? {
            for case .text(let t, _, _, let b, _, _) in layout.pages[0].marks where t == text { return b }
            return nil
        }
        XCTAssertNotNil(baseline("Dec 15"))
        XCTAssertEqual(baseline("Dec 15"), baseline("Send the deck"))
    }

    private func texts(_ layout: PDFLayout) -> [(text: String, role: PDFRole, x: CGFloat, baseline: CGFloat)] {
        layout.pages.flatMap(\.content).compactMap { mark in
            guard case .text(let text, let role, let x, let baseline, _, _) = mark else { return nil }
            return (text, role, x, baseline)
        }
    }

    func testATileValueStaysOnOneLineAtOneSizeForTheRow() {
        let tiles = [ExportTile("Jan 14, 2027", "Last met"), ExportTile("Several a week", "How often"),
                     ExportTile("11 h 40 min", "Time together"), ExportTile("17", "Meetings")]
        let doc = ExportDocument(eyebrow: "Person profile", title: "Sam Carter", monogram: "SC", tiles: tiles,
                                 blocks: [.tiles([ExportTile("4", "Open"), ExportTile("38 min", "Usual length")])], footer: footer)
        var sizes: [CGFloat] = []
        var values: [String] = []
        for mark in texts(PDFComposer.layout(doc, page: .letter)) {
            if case .figureValue(let size) = mark.role { sizes.append(size); values.append(mark.text) }
        }
        XCTAssertEqual(values, ["Jan 14, 2027", "Several a week", "11 h 40 min", "17", "4", "38 min"])
        XCTAssertEqual(Set(sizes.prefix(4)).count, 1)
        XCTAssertLessThan(sizes[0], 17)
        XCTAssertGreaterThanOrEqual(sizes[0], 12)
        XCTAssertEqual(sizes.last, 17)
    }

    func testTheValuesOfOneRowOfTilesStandOnOneLine() {
        let tiles = [ExportTile("3 h 22 min", "Sam talking"), ExportTile("59%", "Average talk share"), ExportTile("1", "Action items"),
                     ExportTile("Oct 2026", "First heard")]
        let shown = texts(PDFComposer.layout(document([.tiles(tiles)]), page: .letter))
        XCTAssertNotNil(shown.first { $0.text == "SHARE" }, "the long label takes two lines")
        let values = shown.filter { if case .figureValue = $0.role { true } else { false } }
        XCTAssertEqual(values.count, 4)
        XCTAssertEqual(Set(values.map { ($0.baseline * 100).rounded() }).count, 1, "a label of two lines moves the whole row's values: \(values)")
    }

    func testABarValueIsNeverCut() {
        let values = ["18 min · 45%", "came 14 of 14 · talks 35%", "3"]
        let doc = document([.bars(values.enumerated().map { ExportBar("Person \($0.offset) with a long name here", value: $0.element, fraction: 0.5) })])
        let layout = PDFComposer.layout(doc, page: .letter)
        let shown = texts(layout)
        for value in values { XCTAssertTrue(shown.contains { $0.text == value }, "cut: \(value)") }
        XCTAssertFalse(shown.contains { $0.text.hasSuffix("…") })
        let tracks = layout.pages[0].marks.compactMap { mark -> CGRect? in
            if case .rect(let rect, PDFStyle.fill, _) = mark, rect.height == PDFStyle.barTrack { return rect }
            return nil
        }
        let firstValue = shown.filter { values.contains($0.text) }.map(\.x).min() ?? 0
        XCTAssertEqual(tracks.count, 3)
        for track in tracks { XCTAssertLessThan(track.maxX, firstValue) }
    }

    func testATableSizesItsColumnsFromTheirContent() {
        let titles = ["Date", "Title", "Spoke or invited", "Of your meetings", "Talk balance", "Typical length", "Longest turn"]
        let table = ExportTable(columns: titles.map { ExportColumn($0) },
                                rows: (0..<5).map { _ in [.text("Dec 12, 2026"), .text("Weekly sync"), .text("spoke"), .text("12%"),
                                                          .text("even"), .text("38 min"), .text("15 s at 0:00")] })
        let shown = texts(PDFComposer.layout(document([.section("History"), .table(table)]), page: .letter))
        let headers = shown.filter { $0.role == .tableHeader }
        XCTAssertFalse(headers.contains { $0.text.hasSuffix("…") })
        let joined = squeezed(headers.map(\.text).joined())
        for title in titles { XCTAssertTrue(joined.contains(squeezed(title)), "header: \(title)") }
        XCTAssertEqual(shown.filter { $0.text == "15 s at 0:00" }.count, 5)
        XCTAssertEqual(shown.filter { $0.text == "Dec 12, 2026" }.count, 5)
    }

    func testAChartAxisHoldsOnlyTheNumberInsideItsOwnBox() {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let points = (0..<10).map { ExportPoint(start.addingTimeInterval(Double($0) * 604_800), 120 + Double($0 * 5)) }
        let doc = document([.charts([ExportChart(title: "Talk share", points: points.map { ExportPoint($0.date, $0.value / 4) }, unit: "%"),
                                     ExportChart(title: "Pace", points: points, unit: "words a minute")])])
        let shown = texts(PDFComposer.layout(doc, page: .letter))
        let axis = shown.filter { $0.role == .axis }
        XCTAssertFalse(axis.contains { $0.text.contains("words") })
        XCTAssertTrue(axis.contains { $0.text.hasSuffix("%") })
        XCTAssertTrue(shown.contains { $0.text == "words a minute" && $0.role == .secondary })
        let chartWidth = (612 - PDFStyle.marginX * 2 - PDFStyle.chartGap) / 2
        let rightBox = PDFStyle.marginX + chartWidth + PDFStyle.chartGap
        for label in axis where ["165", "120"].contains(label.text) { XCTAssertGreaterThanOrEqual(label.x, rightBox) }
        for label in axis where label.text.hasSuffix("%") {
            XCTAssertGreaterThanOrEqual(label.x, PDFStyle.marginX)
            XCTAssertLessThan(label.x, rightBox - PDFStyle.chartGap)
        }
    }

    func testEveryPairOfBlocksInASectionHasTheBlockGap() {
        let kinds: [ExportBlock] = [
            .text("A line", .body), .list([ExportItem("Item")], .bullet), .facts([ExportFact("Label", "Value")]),
            .tiles([ExportTile("4", "Open")]), .tags(["Budget"]), .bars([ExportBar("Bar", value: "1", fraction: 0.5)]),
            .charts([ExportChart(title: "Chart", points: [])]),
            .table(ExportTable(columns: [ExportColumn("Date")], rows: [[.text("Dec 12")]])),
            .card(title: "Card", blocks: [.text("Inside", .body)]), .quote(ExportQuote("Said", by: "Sam Carter")),
            .transcript([ExportLine(time: "0:01", speaker: "Sam Carter", text: "Hi")]),
        ]
        for first in kinds {
            for second in kinds {
                var layout = PDFBlockLayout(fonts: PDFFonts(), left: 56, width: 500)
                layout.add(.section("Section"), index: 0)
                layout.add(first, index: 1)
                let start = layout.slices.count
                layout.add(second, index: 2)
                guard start < layout.slices.count else { continue }
                var expected = PDFStyle.betweenBlocks
                if case .text = first, case .text = second { expected = PDFStyle.betweenParagraphs }
                XCTAssertEqual(layout.slices[start].gap, expected, "\(first) then \(second)")
            }
        }
    }

    func testATableAfterALabelOrABlockHasRoomAboveItsHeader() {
        let table = ExportBlock.table(ExportTable(columns: [ExportColumn("Date")], rows: [[.text("Dec 12")]]))
        let fonts = PDFFonts()
        let shown = texts(PDFComposer.layout(document([.section("History"), table]), page: .letter))
        let label = shown.first { $0.role == .sectionLabel }!
        let header = shown.first { $0.role == .tableHeader }!
        XCTAssertEqual(header.baseline - label.baseline,
                       PDFStyle.labelToContent + PDFStyle.tableHeaderAbove + fonts.metrics(.tableHeader).capHeight, accuracy: 0.01)
    }

    func testAPageMayEndBetweenTwoRowsOfCharts() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let points = (0..<8).map { ExportPoint(start.addingTimeInterval(Double($0) * 86_400), Double($0)) }
        let charts = ExportBlock.charts((0..<4).map { ExportChart(title: "Chart \($0)", points: points) })
        let split = stride(from: 200, to: 420, by: 10).contains { words in
            let layout = PDFComposer.layout(document([.text(paragraph(words), .body), charts]), page: .letter)
            return layout.pages.filter { $0.content.contains { $0.block == 1 } }.count == 2
        }
        XCTAssertTrue(split)
    }

    func testAOneWordHeaderStaysWhole() {
        let table = ExportTable(columns: [ExportColumn("Meeting", weight: 2), ExportColumn("Spoke or invited"), ExportColumn("Of your meetings"),
                                          ExportColumn("Talk balance"), ExportColumn("Typical reply"), ExportColumn("Longest turn"),
                                          ExportColumn("Cut-ins", trailing: true)],
                                rows: [[.text("Weekly sync"), .text("spoke"), .text("10"), .text("Sam talks more"), .text("2 s"),
                                        .text("15 s at 0:10"), .text("0")]])
        let headers = texts(PDFComposer.layout(document([.table(table)]), page: .letter)).filter { $0.role == .tableHeader }
        XCTAssertTrue(headers.contains { $0.text == "CUT-INS" }, "\(headers.map { ($0.text, $0.x) })")
    }

    func testALongTableHasItsHeaderOnEveryPage() {
        let table = ExportTable(columns: [ExportColumn("Date"), ExportColumn("Title", weight: 3), ExportColumn("Length", trailing: true)],
                                rows: (0..<300).map { [.text("Dec \($0 % 28 + 1)"), .text("Weekly sync \($0)"), .number(Double($0), decimals: 0)] })
        let layout = PDFComposer.layout(document([.section("Meetings"), .table(table)]), page: .letter)
        XCTAssertGreaterThan(layout.pages.count, 5)
        for page in layout.pages {
            let roles = page.content.compactMap(\.role)
            guard roles.contains(.tableCell) else { continue }
            let header = roles.firstIndex(of: .tableHeader)
            XCTAssertNotNil(header)
            XCTAssertLessThan(header ?? .max, roles.firstIndex(of: .tableCell) ?? 0)
        }
        let text = pdfText(PDFComposer.data(document([.table(table)]), page: .letter))
        XCTAssertTrue(text.contains("Weekly sync 299"))
    }

    func testABlockTallerThanAPageSplitsWhereItMust() {
        let long = paragraph(2_400)
        let card = ExportBlock.card(title: "How to present to Sam", blocks: (0..<40).map { .text(paragraph(40, seed: $0), .body) })
        for doc in [document([.text(long, .body)]), document([.text("Before", .body), card, .text("After", .body)])] {
            let data = PDFComposer.data(doc, page: .letter)
            XCTAssertGreaterThan(PDFComposer.pageCount(data), 1)
            let text = squeezed(pdfText(data))
            let drawn = squeezed(PDFComposer.layout(doc, page: .letter).pages.flatMap(\.content).compactMap(\.text).joined())
            for string in doc.allText {
                XCTAssertTrue(drawn.contains(squeezed(string)) || string == footer, "missing: \(string.prefix(30))")
                XCTAssertTrue(text.contains(squeezed(String(string.suffix(40)))))
            }
        }
        // A card that fits a page is never cut: it moves whole to the next one.
        let filler = (0..<5).map { ExportBlock.text(paragraph(90, seed: $0), .body) }
        let small = ExportBlock.card(title: "Card", blocks: [.text(paragraph(60), .body)])
        let layout = PDFComposer.layout(document(filler + [small]), page: .letter)
        let pagesWithCard = layout.pages.filter { $0.content.contains { $0.block == filler.count } }
        XCTAssertEqual(pagesWithCard.count, 1)
    }

    func testAnyScriptAndAVeryLongWordGiveAValidPDF() {
        let word = String(repeating: "x", count: 400)
        let doc = ExportDocument(eyebrow: "Person profile", title: "Ana Ruiz 🎉 王小明 مرحبا / : test", subtitle: ["مرحبا بالعالم"],
                                 monogram: "AR", blocks: [.text(word, .body), .tags(["📈 growth", "数据"]),
                                                          .table(ExportTable(columns: [ExportColumn("Title")], rows: [[.text(word)]]))],
                                 footer: "Ana Ruiz 🎉 · Exported Dec 17, 2026")
        let data = PDFComposer.data(doc, page: .letter)
        XCTAssertEqual(PDFComposer.pageCount(data), 1)
        let text = squeezed(pdfText(data))
        XCTAssertTrue(text.contains(word))
        XCTAssertTrue(text.contains("王小明"))
        let layout = PDFComposer.layout(doc, page: .letter)
        let longLines = layout.pages[0].content.filter { $0.text?.hasPrefix("xxx") == true }
        XCTAssertGreaterThan(longLines.count, 2)
    }

    func testALongTranscriptComposesQuicklyOffTheMainThread() async {
        let speakers = ["Avery Webb", "Sam Carter", "Ana Ruiz"]
        let lines = (0..<2_500).map { (i: Int) -> ExportLine in
            let seconds: Int = i * 4
            let time = String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
            let speaker: String = speakers[(i / 2) % 3]
            return ExportLine(time: time, speaker: speaker, text: paragraph(10 + i % 25, seed: i), isOwner: speaker == "Avery Webb")
        }
        let doc = document([.section("Transcript"), .transcript(lines)])
        let started = Date()
        let (pages, onMain) = await Task.detached(priority: .utility) {
            Self.compose(doc)
        }.value
        XCTAssertFalse(onMain)
        XCTAssertGreaterThan(pages, 50)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    private static func compose(_ doc: ExportDocument) -> (pages: Int, onMain: Bool) {
        (PDFComposer.pageCount(PDFComposer.data(doc, page: .letter)), Thread.isMainThread)
    }

    func testTheSpeakerIsNamedOnlyWhereTheSpeakerChanges() {
        let lines = [ExportLine(time: "0:01", speaker: "Sam Carter", text: "Hi"),
                     ExportLine(time: "0:02", speaker: "Sam Carter", text: "Again"),
                     ExportLine(time: "0:03", speaker: "Avery Webb", text: "Hello", isOwner: true)]
        let layout = PDFComposer.layout(document([.transcript(lines)]), page: .letter)
        let speakers = layout.pages[0].content.filter { $0.role == .speaker }
        XCTAssertEqual(speakers.compactMap(\.text), ["Sam Carter", "Avery Webb"])
        if case .text(_, _, _, _, let color, _) = speakers[1] { XCTAssertEqual(color, PDFStyle.accent) }
    }

    func testThePageBreakStartsANewPage() {
        let layout = PDFComposer.layout(document([.text("One", .body), .pageBreak, .text("Two", .body)]), page: .letter)
        XCTAssertEqual(layout.pages.count, 2)
        XCTAssertEqual(layout.pages[1].content.first?.text, "Two")
    }

    func testTheSampleWithEveryBlock() {
        let sample = Self.allBlocks()
        let data = PDFComposer.data(sample, page: .letter)
        XCTAssertGreaterThan(PDFComposer.pageCount(data), 2)
        ExportSamples.write(ExportResult(name: "Sam Carter - Profile", content: .document(sample)), "all-blocks.pdf")
        ExportSamples.write(ExportResult(name: "Sam Carter - Profile", content: .document(ExportDocument(
            eyebrow: "Person profile", title: "Sam Carter", subtitle: ["Engineer"], monogram: "SC", blocks: [], footer: footer))),
            "empty.pdf")
        let card = ExportBlock.card(title: "How to present to Ana", blocks: (0..<16).map { i in
            i % 4 == 3 ? .list([ExportItem("Bring the table"), ExportItem("Say what is not known yet")], .bullet) : .text(Self.long(i), .body)
        })
        let stress = ExportDocument(eyebrow: "Meeting", title: "Quarterly planning 🎉 with the platform group, 王小明, and مرحبا / finance: the long one",
                                    subtitle: ["Dec 12, 2026 · 2:05 PM · 1 h 12 min"],
                                    blocks: [.section("Notes"), .text(String(repeating: "x", count: 400), .body),
                                             .tags(["📈 growth", "数据", "مرحبا"]), card, .text("After the card.", .body)],
                                    footer: "Quarterly planning 🎉 with the platform group, 王小明, and مرحبا / finance: the long one · Exported Dec 17, 2026")
        ExportSamples.write(ExportResult(name: "stress", content: .document(stress)), "stress.pdf")
    }

    private static func long(_ seed: Int) -> String {
        let pool = ["Ana", "reads", "the", "numbers", "first", "and", "asks", "what", "changed", "since", "the", "last", "review"]
        return (0..<70).map { pool[($0 * 7 + seed) % pool.count] }.joined(separator: " ") + "."
    }

    // MARK: The sample

    static func allBlocks() -> ExportDocument {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 10))!
        func day(_ n: Int) -> Date { start.addingTimeInterval(Double(n) * 86_400) }
        let talk = (0..<28).map { ExportPoint(day($0 * 6), 38 + 14 * sin(Double($0) / 3) + Double($0 % 4) * 3) }
        let talkLine = stride(from: 0, to: 28, by: 4).map { ExportPoint(day($0 * 6 + 9), 40 + 10 * sin(Double($0) / 3)) }
        let questions = (0..<24).map { ExportPoint(day($0 * 7), Double(3 + ($0 * 5) % 9)) }
        let questionLine = stride(from: 0, to: 24, by: 4).map { ExportPoint(day($0 * 7 + 10), Double(5 + $0 % 3)) }
        let pace = (0..<24).map { ExportPoint(day($0 * 7), 138 + Double(($0 * 11) % 29)) }
        let paceLine = stride(from: 0, to: 24, by: 4).map { ExportPoint(day($0 * 7 + 10), 148 + Double($0 % 5)) }
        let talkTable = ExportTable(
            columns: [ExportColumn("Meeting", weight: 2), ExportColumn("Spoke or invited"), ExportColumn("Of your meetings", trailing: true),
                      ExportColumn("Talk balance"), ExportColumn("Typical reply", trailing: true), ExportColumn("Longest turn"),
                      ExportColumn("Cut-ins", trailing: true)],
            rows: (0..<6).map { (i: Int) -> [ExportCell] in
                let role: String = i % 3 == 0 ? "invited" : "spoke"
                let balance: String = i % 2 == 0 ? "even" : "Sam talks more"
                let turn: String = "\(15 + i * 9) s at \(i):\(10 + i * 7)"
                return [.text(["Weekly sync", "Roadmap review", "1:1 Sam and Avery"][i % 3]), .text(role), .number(Double(10 + i * 7), decimals: 0), .text(balance),
                        .text("\(2 + i) s"), .text(turn), .number(Double(i % 4), decimals: 0)]
            })

        let titles = ["Weekly sync", "Roadmap review", "1:1 Sam and Avery", "Budget check-in", "Launch prep", "Customer call"]
        let rows: [[ExportCell]] = (0..<40).map { i in
            [.date(day(200 - i * 5)), .text(titles[i % titles.count] + (i % 7 == 0 ? " with the platform group and finance" : "")),
             .number(Double(25 + (i * 13) % 50), decimals: 0), .text(i % 4 == 0 ? "invited" : "spoke")]
        }
        let speakers = [("Sam Carter", false), ("Avery Webb", true), ("Ana Ruiz", false)]
        let sentences = ["Let us start with the numbers from last week.", "The launch moved to the second week of January, so the plan needs a new date for the review.",
                         "I can send the deck by Friday.", "Good. Who owns the customer notes?", "Ana does, and she shared them yesterday in the channel.",
                         "Then we are on track. The one open point is the budget for the second quarter, which we still need to agree with finance before the end of the month."]
        var transcript: [ExportLine] = []
        var who = 0
        for i in 0..<60 {
            if i % 3 == 0 || i % 7 == 0 { who = (who + 1) % speakers.count }
            let seconds = 12 + i * 23
            transcript.append(ExportLine(time: String(format: "%d:%02d", seconds / 60, seconds % 60), speaker: speakers[who].0,
                                         text: sentences[(i * 5) % sentences.count], isOwner: speakers[who].1))
        }

        return ExportDocument(
            eyebrow: "Person profile", title: "Sam Carter",
            subtitle: ["Senior Engineer · Platform · Northwind Labs", "sam.carter@example.com · sam@example.org"],
            monogram: "SC",
            tiles: [ExportTile("17", "Meetings", note: "spoke in 14, invited to 3"), ExportTile("Jan 14, 2027", "Last met", note: "5 days ago"),
                    ExportTile("Several a week", "How often", note: "6 in the last 90 days"), ExportTile("11 h 40 min", "Time together")],
            blocks: [
                .section("Next time I see Sam"),
                .list([ExportItem("Agree on the budget for the second quarter", detail: "From Roadmap review on Nov 12", trailing: "Nov 12"),
                       ExportItem("Ask about the hiring plan for the platform group"),
                       ExportItem("Share the launch checklist", detail: "Discussed on Dec 12", trailing: "Dec 12", done: true)], .check),
                .section("How to present to Sam"),
                .card(title: "Lead with the numbers", blocks: [
                    .text("Sam reads a page before the meeting and asks about the data behind each claim. Bring the table, not the summary, and say what you do not know yet.", .body),
                    .list([ExportItem("Start with the decision you need"), ExportItem("Show the numbers before the story"),
                           ExportItem("Leave room for questions at the end")], .bullet),
                ]),
                .section("By the numbers"),
                .facts([ExportFact("Their talk time", "6 h 12 min"), ExportFact("Average talk share", "41%"),
                        ExportFact("Action items", "23, of which 4 are open"), ExportFact("First heard", "Mar 3, 2026, in Kickoff with the platform group")]),
                .subsection("Together"),
                .bars([ExportBar("Your share one to one", value: "18 min · 45%", fraction: 0.45, strong: true),
                       ExportBar("Your share in groups", value: "28%", fraction: 0.28),
                       ExportBar("Open tasks for Sam", value: "4", fraction: 0.2)]),
                .tiles([ExportTile("Tue 10:00", "Usual time"), ExportTile("4", "Open tasks"), ExportTile("38 min", "Usual length")]),
                .section("Topics"),
                .tags(["Budget", "Launch", "Hiring", "Platform", "Customer notes", "Roadmap", "Q2 planning", "Finance", "Security review"]),
                .subsection("Often with"),
                .bars([ExportBar("Ana Ruiz", value: "came 14 of 14 · talks 35%", fraction: 1),
                       ExportBar("Platform group", value: "came 7 of 9 · talks 12%", fraction: 0.58),
                       ExportBar("Finance team", value: "came 3 of 6 · talks 4%", fraction: 0.25)]),
                .section("How you two talk"),
                .text("Sam starts most meetings and asks more questions than the people you usually meet. Replies come fast.", .lead),
                .charts([ExportChart(title: "Your talk share", caption: "Steady over the last six months.", points: talk, line: talkLine,
                                     band: 35...50, unit: "%"),
                         ExportChart(title: "Questions you ask", caption: "More than usual since October.", points: questions,
                                     line: questionLine, band: 4...7),
                         ExportChart(title: "Pace", caption: "Faster in groups than one to one.", points: pace, line: paceLine,
                                     band: 140...160, unit: "words a minute"),
                         ExportChart(title: "Cut-ins", caption: "Fewer since November.", points: questions, unit: "s")]),
                .text("Each dot is one meeting; the line is the median of each step.", .note),
                .section("Tasks"),
                .list([ExportItem("Send the deck", detail: "Weekly sync · Dec 12", trailing: "Dec 15"),
                       ExportItem("Review the hiring plan", detail: "1:1 Sam and Avery · Dec 5", trailing: "Dec 19"),
                       ExportItem("Share the customer notes", detail: "Launch prep · Nov 28")], .number),
                .section("What you confirmed"),
                .quote(ExportQuote("We ship only when the security review is done, even if the date moves.", by: "Sam Carter", at: "Nov 12, 14:05")),
                .table(talkTable),
                .text("Sam prefers written updates before a meeting. Confirmed on Nov 20.", .secondary),
                .section("Meetings"),
                .table(ExportTable(columns: [ExportColumn("Date", weight: 1.2), ExportColumn("Title", weight: 3.4),
                                             ExportColumn("Length", trailing: true, weight: 0.8), ExportColumn("", weight: 0.8)],
                                   rows: rows)),
                .text("and 37 earlier meetings", .note),
                .section("Transcript of Weekly sync"),
                .transcript(transcript),
            ],
            footer: "Sam Carter · Exported Dec 17, 2026")
    }
}
