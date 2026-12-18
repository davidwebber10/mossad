import CoreGraphics
import Foundation
import XCTest
@testable import MossadCore

/// The person's blocks in the composer: the hero, the week bars, the read, the dials, the pairs with the talk split,
/// and the phrase chips.
final class PDFPersonBlocksTests: XCTestCase {
    private let footer = "Sam Carter · Exported Dec 17, 2026"
    private let margin = PDFStyle.marginX

    private func document(_ blocks: [ExportBlock]) -> ExportDocument {
        ExportDocument(eyebrow: "Person profile", title: "Sam Carter", blocks: blocks, footer: footer)
    }

    private func squeezed(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }

    private func paragraph(_ words: Int) -> String {
        let pool = ["budget", "review", "launch", "the", "plan", "numbers", "quarter", "team", "a", "customer", "ship", "notes"]
        return (0..<words).map { pool[$0 % pool.count] }.joined(separator: " ")
    }

    private typealias Shown = (text: String, role: PDFRole, x: CGFloat, baseline: CGFloat, color: PDFColor, block: Int?)

    private func texts(_ page: PDFLayoutPage) -> [Shown] {
        page.content.compactMap { mark in
            guard case .text(let text, let role, let x, let baseline, let color, let block) = mark else { return nil }
            return (text, role, x, baseline, color, block)
        }
    }

    private func texts(_ layout: PDFLayout) -> [Shown] { layout.pages.flatMap { texts($0) } }

    private func rects(_ page: PDFLayoutPage) -> [(rect: CGRect, color: PDFColor)] {
        page.marks.compactMap { if case .rect(let r, let c, _) = $0 { (r, c) } else { nil } }
    }

    private func circles(_ page: PDFLayoutPage) -> [(rect: CGRect, color: PDFColor)] {
        page.marks.compactMap { if case .circle(let r, let c) = $0 { (r, c) } else { nil } }
    }

    private func rings(_ page: PDFLayoutPage) -> [CGRect] {
        page.marks.compactMap { if case .ring(let r, _, _) = $0 { r } else { nil } }
    }

    private func paths(_ page: PDFLayoutPage) -> [[CGPoint]] {
        page.marks.compactMap { if case .path(let p, _, _) = $0 { p } else { nil } }
    }

    private func first(_ shown: [Shown], _ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Shown {
        try XCTUnwrap(shown.first { $0.text == text }, "no \(text)", file: file, line: line)
    }

    /// The text a block drew, in the order it was drawn, with no case and no spaces.
    private func drawn(_ layout: PDFLayout, block: Int) -> String {
        squeezed(layout.pages.flatMap(\.marks).filter { $0.block == block }.compactMap(\.text).joined())
    }

    static let fullHero = ExportHero(
        name: "Sam Carter", subtitle: "VP Finance · Northwind", detail: "sam@example.com", label: "How Sam works", archetype: "The Auditor",
        line: "Sam checks the numbers before the story. She looks at what can go wrong first, and she seldom decides in the room.",
        superpower: "Finds the weak number in a plan before it costs money.",
        kryptonite: "A number that you cannot source. Sam stops listening there.",
        figures: [ExportTile("37", "meetings"), ExportTile("Dec 10", "last met"), ExportTile("Each week", "how often"),
                  ExportTile("18 h", "time together")])

    // MARK: The hero

    func testTheHeroTakesThePlaceOfTheHeader() throws {
        let doc = document([.hero(Self.fullHero), .section("Pulse")])
        let layout = PDFComposer.layout(doc, page: .letter)
        let shown = texts(layout)
        XCTAssertEqual(shown.filter { $0.text == "Sam Carter" }.count, 1, "the name once, in the hero")
        XCTAssertEqual(try first(shown, "Sam Carter").role, .display)
        XCTAssertEqual(shown.first?.text, "PERSON PROFILE", "the document's eyebrow opens the page")
        XCTAssertEqual(shown.first?.role, .eyebrow)
        XCTAssertEqual(try first(shown, "VP Finance · Northwind").role, .subtitle)
        XCTAssertGreaterThan(try first(shown, "sam@example.com").baseline, try first(shown, "VP Finance · Northwind").baseline)
        XCTAssertEqual(try first(shown, "The Auditor").role, .archetype)
        for label in ["HOW SAM WORKS", "SUPERPOWER", "KRYPTONITE"] { XCTAssertNotNil(shown.first { $0.text == label }, label) }
        // One short accent rule opens the panel, over its label.
        let rules = rects(layout.pages[0]).filter { $0.color == PDFStyle.accent }
        XCTAssertEqual(rules.map(\.rect.size), [PDFStyle.panelKicker])
        XCTAssertEqual(rules.first?.rect.minX, try first(shown, "HOW SAM WORKS").x)
        XCTAssertLessThan(rules.first?.rect.maxY ?? .infinity, try first(shown, "HOW SAM WORKS").baseline - 6)
        for value in ["37", "Dec 10", "Each week", "18 h"] { XCTAssertTrue(shown.contains { $0.text == value }, value) }
        // The eye goes down the page: the name, the archetype, the figures.
        let name = try first(shown, "Sam Carter"), archetype = try first(shown, "The Auditor"), figure = try first(shown, "37")
        XCTAssertLessThan(name.baseline, archetype.baseline)
        XCTAssertLessThan(archetype.baseline, figure.baseline)
        // Every text of the hero is drawn, in the order the document holds it.
        let text = drawn(layout, block: 0)
        var cursor = text.startIndex
        for string in doc.blocks[0].allText {
            let found = try XCTUnwrap(text.range(of: squeezed(string), range: cursor..<text.endIndex), "missing or out of order: \(string)")
            cursor = found.upperBound
        }
        let pdf = squeezed(pdfText(PDFComposer.data(doc, page: .letter)))
        for string in ["Sam Carter", "Person profile", "The Auditor", "Superpower", "Kryptonite", "How Sam works"] {
            XCTAssertTrue(pdf.contains(squeezed(string)), "not in the PDF: \(string)")
        }
    }

    func testTheTwoSentencesStandSideBySideInsideThePanel() throws {
        for page in [ExportPage.letter, .a4] {
            let laid = PDFComposer.layout(document([.hero(Self.fullHero)]), page: page).pages[0]
            let shown = texts(laid)
            let power = try first(shown, "SUPERPOWER"), kryptonite = try first(shown, "KRYPTONITE")
            XCTAssertEqual(power.baseline, kryptonite.baseline, accuracy: 0.01, "on one line")
            XCTAssertGreaterThan(kryptonite.x, power.x + 150, "beside")
            XCTAssertGreaterThan(power.baseline, try first(shown, "The Auditor").baseline, "under the archetype")
            let width = page.size.width - margin * 2
            let panel = try XCTUnwrap(rects(laid).first { $0.color == PDFStyle.accentTint && abs($0.rect.width - width) < 0.01 }?.rect)
            let fonts = PDFFonts()
            let figures = try first(shown, "37"), address = try first(shown, "sam@example.com")
            for t in shown where t.baseline > address.baseline && t.baseline < figures.baseline - 30 {
                XCTAssertGreaterThanOrEqual(t.x, panel.minX + PDFStyle.panelPadding - 0.01, t.text)
                XCTAssertLessThanOrEqual(t.x + fonts.width(t.text, t.role), panel.maxX - PDFStyle.panelPadding + 0.5, t.text)
                XCTAssertGreaterThan(t.baseline, panel.minY, t.text)
                XCTAssertLessThan(t.baseline, panel.maxY, t.text)
            }
            XCTAssertGreaterThan(figures.baseline, panel.maxY, "the figures under the panel")
        }
    }

    func testOnANarrowColumnTheTwoSentencesStack() throws {
        var layout = PDFBlockLayout(fonts: PDFFonts(), left: 40, width: 300)
        layout.add(.hero(Self.fullHero), index: 0)
        let marks = layout.slices.flatMap { slice in slice.marks.compactMap { m -> (String, CGFloat, CGFloat)? in
            if case .text(let t, _, let x, let b, _, _) = m { (t, x, b) } else { nil }
        } }
        let panel = marks.filter { $0.0 == "SUPERPOWER" || $0.0 == "KRYPTONITE" }
        XCTAssertEqual(panel.count, 2)
        guard panel.count == 2 else { return }
        XCTAssertEqual(panel[0].1, panel[1].1, "on one left edge")
        XCTAssertGreaterThan(panel[1].2, panel[0].2 + 20, "one under the other")
    }

    func testOneSentenceAloneShowsWithItsLabel() throws {
        var hero = Self.fullHero
        hero.superpower = nil
        let shown = texts(PDFComposer.layout(document([.hero(hero)]), page: .letter))
        XCTAssertNil(shown.first { $0.text == "SUPERPOWER" })
        XCTAssertNotNil(shown.first { $0.text == "KRYPTONITE" })
        XCTAssertEqual(try first(shown, "KRYPTONITE").x, try first(shown, "The Auditor").x)
        hero.kryptonite = nil
        let bare = PDFComposer.layout(document([.hero(hero)]), page: .letter)
        XCTAssertNil(texts(bare).first { $0.text == "KRYPTONITE" })
        XCTAssertNotNil(texts(bare).first { $0.text == "The Auditor" })
    }

    func testAHeroWithNoArchetypeHasNoPanel() throws {
        let hero = ExportHero(name: "Lee Park", subtitle: nil, label: "How Lee works", archetype: nil, line: "A line alone",
                              superpower: "A strength alone", kryptonite: "A weak place alone", figures: [ExportTile("3", "meetings")])
        let doc = document([.hero(hero)])
        let layout = PDFComposer.layout(doc, page: .letter)
        let shown = texts(layout)
        XCTAssertFalse(shown.contains { $0.text.contains("alone") || $0.text == "HOW LEE WORKS" }, "no line or sentence with no archetype")
        XCTAssertFalse(rects(layout.pages[0]).contains { $0.color == PDFStyle.accentTint }, "no tinted panel")
        XCTAssertNotNil(shown.first { $0.text == "Lee Park" })
        XCTAssertNotNil(shown.first { $0.text == "3" })
        XCTAssertEqual(doc.allText, ["Person profile", "Lee Park", "3", "meetings", footer])
        // The figures sit as close under the name as a header's tiles do.
        let plain = ExportDocument(eyebrow: "Person profile", title: "Lee Park", tiles: [ExportTile("3", "meetings")], blocks: [], footer: footer)
        let header = texts(PDFComposer.layout(plain, page: .letter))
        let gap = try first(shown, "3").baseline - (try first(shown, "Lee Park").baseline)
        let usual = try first(header, "3").baseline - (try first(header, "Lee Park").baseline)
        XCTAssertEqual(gap, usual, accuracy: 6)
    }

    func testTheHeroAsASecondBlockKeepsTheHeader() {
        let doc = ExportDocument(eyebrow: "Person profile", title: "Sam Carter", monogram: "SC", blocks: [.text("First", .body), .hero(Self.fullHero)],
                                 footer: footer)
        let shown = texts(PDFComposer.layout(doc, page: .letter))
        XCTAssertEqual(shown.filter { $0.text == "Sam Carter" }.count, 2)
        XCTAssertEqual(shown.filter { $0.role == .eyebrow && $0.text == "PERSON PROFILE" }.count, 1)
    }

    func testAMonogramStandsLeftOfTheName() throws {
        var hero = Self.fullHero
        hero.monogram = "SC"
        let page = PDFComposer.layout(document([.hero(hero)]), page: .letter).pages[0]
        let shown = texts(page)
        let initials = try first(shown, "SC")
        XCTAssertEqual(initials.role, .monogram)
        XCTAssertLessThan(initials.x, try first(shown, "Sam Carter").x)
        XCTAssertTrue(circles(page).contains { $0.rect.width == PDFStyle.heroMonogram && $0.rect.minX == margin })
    }

    // MARK: Weeks

    private var weeks: ExportWeeks {
        var counts = (0..<26).map { [1, 2, 1, 3, 2, 1][$0 % 6] }
        counts[4] = 0
        counts[17] = 0
        counts[25] = 4
        return ExportWeeks(counts: counts, labels: [ExportWeeks.Label(index: 0, text: "Jul"), ExportWeeks.Label(index: 4, text: "Aug"),
                                                    ExportWeeks.Label(index: 9, text: "Sep")],
                           state: "In rhythm · 6 weeks in a row", stateTone: .good,
                           facts: [ExportFact("your usual rhythm", "Each week"), ExportFact("longest gap, in August", "3 weeks"),
                                   ExportFact("first met", "Mar 2025")])
    }

    func testWeeksDrawOneBarAWeekOnOneScale() throws {
        let page = PDFComposer.layout(document([.section("Pulse"), .weeks(weeks)]), page: .letter).pages[0]
        let bars = rects(page).filter { $0.color == PDFStyle.weekBar || $0.color == PDFStyle.weekEmpty }.map(\.rect).sorted { $0.minX < $1.minX }
        XCTAssertEqual(bars.count, 26)
        guard bars.count == 26 else { return }
        XCTAssertEqual(Set(bars.map { ($0.width * 100).rounded() }).count, 1, "every week as wide")
        XCTAssertEqual(Set(bars.map { ($0.maxY * 100).rounded() }).count, 1, "on one baseline")
        XCTAssertLessThan(bars[4].height, 2, "a week with no meeting is a thin mark")
        XCTAssertLessThan(bars[17].height, 2)
        XCTAssertGreaterThan(bars[4].height, 0, "and never a missing bar")
        XCTAssertEqual(bars[25].height, PDFStyle.weeksPlot, accuracy: 0.01, "the most meetings fill the height")
        XCTAssertEqual(bars[3].height, PDFStyle.weeksPlot * 3 / 4, accuracy: 0.01)
        XCTAssertEqual(bars[0].height, PDFStyle.weeksPlot / 4, accuracy: 0.01)
        XCTAssertEqual(bars[0].minX, margin, accuracy: 0.01)
        XCTAssertEqual(bars[25].maxX, 612 - margin, accuracy: 0.01, "the bars span the column")
        let shown = texts(page)
        for words in ["In rhythm · 6 weeks in a row", "Jul", "Aug", "Sep", "Each week", "your usual rhythm", "3 weeks", "Mar 2025", "first met"] {
            XCTAssertNotNil(shown.first { $0.text == words }, words)
        }
        XCTAssertEqual(try first(shown, "Aug").x, bars[4].minX, accuracy: 0.01, "under the first bar of its month")
        XCTAssertGreaterThan(try first(shown, "Aug").baseline, bars[4].maxY)
        // The state in its capsule above the bars, with the tone's dot.
        let state = try first(shown, "In rhythm · 6 weeks in a row")
        XCTAssertEqual(state.color, PDFStyle.done)
        XCTAssertLessThan(state.baseline, bars[25].minY)
        XCTAssertTrue(circles(page).contains { $0.color == PDFStyle.done })
        // Each fact's value over its label, under the month names.
        XCTAssertLessThan(try first(shown, "Each week").baseline, try first(shown, "your usual rhythm").baseline)
        XCTAssertGreaterThan(try first(shown, "Each week").baseline, try first(shown, "Aug").baseline)
        XCTAssertEqual(try first(shown, "Each week").x, try first(shown, "your usual rhythm").x)
        XCTAssertGreaterThan(try first(shown, "3 weeks").x, try first(shown, "Each week").x + 100)
    }

    func testOneMeetingInEachWeekIsNotARowOfFullBars() {
        let weekly = PDFComposer.layout(document([.weeks(ExportWeeks(counts: Array(repeating: 1, count: 26)))]), page: .letter).pages[0]
        let bars = rects(weekly).filter { $0.color == PDFStyle.weekBar }.map(\.rect)
        XCTAssertEqual(bars.count, 26)
        XCTAssertTrue(bars.allSatisfy { abs($0.height - PDFStyle.weeksPlot / 2) < 0.01 }, "one meeting is half of the height, so a week with two shows")
        let two = PDFComposer.layout(document([.weeks(ExportWeeks(counts: [1, 2])), .text("After", .body)]), page: .letter).pages[0]
        XCTAssertEqual(rects(two).filter { $0.color == PDFStyle.weekBar }.map(\.rect.height).max() ?? 0, PDFStyle.weeksPlot, accuracy: 0.01)
        // The plot is as high as its highest bar: no empty band over low bars.
        let one = PDFComposer.layout(document([.weeks(ExportWeeks(counts: [1, 1])), .text("After", .body)]), page: .letter).pages[0]
        let after = { (page: PDFLayoutPage) in self.texts(page).first { $0.text == "After" }?.baseline ?? 0 }
        XCTAssertEqual(after(two) - after(one), PDFStyle.weeksPlot / 2, accuracy: 0.01)
    }

    func testTheToneOfTheStateIsItsColor() throws {
        for (tone, color) in [(ExportWeeks.Tone.good, PDFStyle.done), (.attention, PDFStyle.accent), (.plain, PDFStyle.secondary)] {
            let page = PDFComposer.layout(document([.weeks(ExportWeeks(counts: [1, 2], state: "Quiet for 6 weeks", stateTone: tone))]), page: .letter)
            XCTAssertEqual(try first(texts(page), "Quiet for 6 weeks").color, color)
        }
        let none = PDFComposer.layout(document([.weeks(ExportWeeks(counts: [1, 2]))]), page: .letter).pages[0]
        XCTAssertTrue(circles(none).isEmpty, "no state, no capsule")
    }

    func testWeeksWithNoMeetingAtAllDrawTheMarksOnly() {
        let page = PDFComposer.layout(document([.weeks(ExportWeeks(counts: Array(repeating: 0, count: 26)))]), page: .letter).pages[0]
        XCTAssertEqual(rects(page).filter { $0.color == PDFStyle.weekEmpty }.count, 26)
        XCTAssertFalse(rects(page).contains { $0.color == PDFStyle.weekBar })
    }

    func testMonthNamesThatWouldTouchAreLeftOutAndManyWeeksStillFit() throws {
        let labels = [ExportWeeks.Label(index: 0, text: "September"), ExportWeeks.Label(index: 1, text: "October"),
                      ExportWeeks.Label(index: 6, text: "November")]
        let page = PDFComposer.layout(document([.weeks(ExportWeeks(counts: Array(repeating: 1, count: 26), labels: labels))]), page: .letter).pages[0]
        let shown = texts(page)
        XCTAssertNotNil(shown.first { $0.text == "September" })
        XCTAssertNil(shown.first { $0.text == "October" }, "it would run into the name before it")
        XCTAssertNotNil(shown.first { $0.text == "November" })
        let year = PDFComposer.layout(document([.weeks(ExportWeeks(counts: Array(repeating: 2, count: 104)))]), page: .a4).pages[0]
        let bars = rects(year).filter { $0.color == PDFStyle.weekBar }.map(\.rect)
        XCTAssertEqual(bars.count, 104)
        guard bars.count == 104 else { return }
        XCTAssertLessThanOrEqual(bars.map(\.maxX).max() ?? 0, 595 - margin + 0.01)
        XCTAssertGreaterThan(bars[0].width, 1)
    }

    // MARK: The read

    private let read = ExportRead(
        headline: "Sam decides from the downside up, and only after she trusts the numbers.",
        sections: [
            ExportRead.Section("How Sam thinks", points: [
                ExportRead.Point("A short “yep” from Sam means that she is listening, not that she agrees. She agrees when she says the plan back in her own words.",
                                 proofs: ["Dec 3 · “what does that compare with?”", "Nov 19 · “yep, go on”"]),
                ExportRead.Point("Sam weighs what can go wrong before what can go right.", proofs: ["Oct 8 · “and if that slips?”"]),
            ]),
            ExportRead.Section("How to engage Sam", points: [
                ExportRead.Point("Lead with the number that Sam will check first.", say: "Here is the number, and here is where it comes from.",
                                 proofs: ["Nov 5 · “where is that from?”"]),
            ]),
        ])

    func testTheReadHasItsTitlesInTheLabelColumnAndItsPointsBesideThem() throws {
        let page = PDFComposer.layout(document([.section("The coach’s read"), .read(read)]), page: .letter).pages[0]
        let shown = texts(page)
        let headline = try XCTUnwrap(shown.first { $0.text.hasPrefix("Sam decides") })
        XCTAssertEqual(headline.role, .lead)
        XCTAssertEqual(headline.x, margin)
        let title = try first(shown, "How Sam thinks")
        XCTAssertEqual(title.role, .subsection)
        XCTAssertEqual(title.x, margin)
        let point = try XCTUnwrap(shown.first { $0.text.hasPrefix("A short") })
        XCTAssertEqual(point.role, .body)
        XCTAssertEqual(title.baseline, point.baseline, accuracy: 0.01, "the title on its first point's first line")
        XCTAssertGreaterThan(point.x, margin + 100)
        XCTAssertGreaterThan(point.baseline, headline.baseline)
        let second = try XCTUnwrap(shown.first { $0.text.hasPrefix("Sam weighs") })
        XCTAssertEqual(second.x, point.x, "every point on one edge")
        XCTAssertEqual(try first(shown, "How to engage Sam").baseline, try XCTUnwrap(shown.first { $0.text.hasPrefix("Lead with") }).baseline, accuracy: 0.01)
    }

    func testAPointHasItsTryLineAndItsProofUnderIt() throws {
        let page = PDFComposer.layout(document([.read(read)]), page: .letter).pages[0]
        let shown = texts(page)
        let point = try XCTUnwrap(shown.first { $0.text.hasPrefix("Lead with") })
        let word = try first(shown, "Try:")
        XCTAssertEqual(word.role, .bodyStrong)
        XCTAssertEqual(word.color, PDFStyle.accent)
        XCTAssertEqual(word.x, point.x)
        XCTAssertGreaterThan(word.baseline, point.baseline)
        // The words to say stand in quote marks, as on the page: the read holds the words alone.
        let say = try first(shown, "“Here is the number, and here is where it comes from.”")
        XCTAssertEqual(say.baseline, word.baseline, accuracy: 0.01, "the sentence follows the word on its line")
        XCTAssertGreaterThan(say.x, word.x + 15)
        XCTAssertEqual(say.role, .body)
        let proof = try first(shown, "Nov 5 · “where is that from?”")
        XCTAssertEqual(proof.color, PDFStyle.secondary, "quiet")
        XCTAssertLessThan(proof.role.spec.size, point.role.spec.size, "and small")
        XCTAssertGreaterThan(proof.baseline, say.baseline)
        XCTAssertGreaterThan(proof.x, point.x)
        XCTAssertTrue(rects(page).contains { abs($0.rect.minX - point.x) < 0.01 && $0.rect.width <= 1 && $0.rect.maxY > proof.baseline - 12 && $0.rect.minY < proof.baseline },
                      "a thin rule beside the proof")
        // The two proofs of the first point, one under the other.
        XCTAssertLessThan(try first(shown, "Dec 3 · “what does that compare with?”").baseline, try first(shown, "Nov 19 · “yep, go on”").baseline)
    }

    func testWordsToSayThatHaveTheirOwnQuoteMarksGetNoSecondPair() throws {
        let own = ExportRead(sections: [ExportRead.Section("How to engage Sam", points: [
            ExportRead.Point("Lead with the number.", say: "“Here is the number.”"), ExportRead.Point("Ask early.", say: "\"What is the risk?\""),
        ])])
        let shown = texts(PDFComposer.layout(document([.read(own)]), page: .letter).pages[0])
        XCTAssertNoThrow(try first(shown, "“Here is the number.”"))
        XCTAssertNoThrow(try first(shown, "\"What is the risk?\""))
    }

    func testAPointNeverSplitsAndATitleStaysWithItsFirstPoint() throws {
        let sections = (0..<4).map { s in
            ExportRead.Section("Section \(s)", points: (0..<4).map { p in
                ExportRead.Point("Point \(s)\(p) " + paragraph(30 + p * 12), say: p % 2 == 0 ? "Say \(s)\(p) " + paragraph(9) : nil,
                                 proofs: ["Proof \(s)\(p) a", "Proof \(s)\(p) b"])
            })
        }
        var split = false
        for words in stride(from: 0, to: 260, by: 7) {
            let layout = PDFComposer.layout(document([.text(paragraph(words), .body), .section("The coach’s read"),
                                                      .read(ExportRead(headline: "Headline " + paragraph(20), sections: sections))]), page: .letter)
            split = split || layout.pages.count > 1
            func pageOf(_ prefix: String) -> Int? { layout.pages.firstIndex { texts($0).contains { $0.text.hasPrefix(prefix) } } }
            for s in 0..<4 {
                for p in 0..<4 {
                    XCTAssertEqual(pageOf("Point \(s)\(p) "), pageOf("Proof \(s)\(p) b"), "point \(s)\(p) is cut after \(words) words")
                }
                XCTAssertEqual(pageOf("Section \(s)"), pageOf("Point \(s)0 "), "the title of section \(s) left its point after \(words) words")
            }
            XCTAssertEqual(pageOf("Headline"), pageOf("Point 00 "), "the headline alone after \(words) words")
            XCTAssertEqual(pageOf("THE COACH’S READ"), pageOf("Headline"), "the label alone after \(words) words")
        }
        XCTAssertTrue(split, "the read went over a page end")
    }

    func testAReadWithNoHeadlineStartsWithItsFirstSection() throws {
        let page = PDFComposer.layout(document([.section("The coach’s read"), .read(ExportRead(sections: read.sections))]), page: .letter).pages[0]
        let shown = texts(page)
        let label = try first(shown, "THE COACH’S READ")
        let title = try first(shown, "How Sam thinks")
        XCTAssertLessThan(title.baseline - label.baseline, 40, "right under the label")
        XCTAssertNil(shown.first { $0.role == .lead })
    }

    // MARK: Dials

    private let dials = [ExportDial(left: "Answer first", right: "Path first", value: 0.15, owner: 0.75, leans: .left),
                         ExportDial(left: "Decides in the room", right: "Takes time", value: 0.8, owner: 0.2, leans: .right),
                         ExportDial(left: "Short turns", right: "Long turns", value: nil),
                         ExportDial(left: "Big picture", right: "Detail", value: 0.5, leans: .none)]

    func testDialWordsStandInTwoCleanColumnsAndTheTracksInTheMiddle() throws {
        let page = PDFComposer.layout(document([.section("Style"), .dials(dials, name: "Sam")]), page: .letter).pages[0]
        let shown = texts(page)
        let fonts = PDFFonts()
        let lefts = try dials.map { try first(shown, $0.left) }
        let rights = try dials.map { try first(shown, $0.right) }
        let leftEnds = lefts.map { $0.x + fonts.width($0.text, $0.role) }
        for end in leftEnds { XCTAssertEqual(end, leftEnds[0], accuracy: 0.5, "the left words end on one edge") }
        for r in rights { XCTAssertEqual(r.x, rights[0].x, accuracy: 0.01, "the right words start on one edge") }
        for (l, r) in zip(lefts, rights) { XCTAssertEqual(l.baseline, r.baseline, accuracy: 0.01) }
        let tracks = rects(page).filter { $0.rect.height == PDFStyle.dialTrack && $0.rect.width > 100 }.map(\.rect)
        XCTAssertEqual(tracks.count, 4)
        for track in tracks {
            XCTAssertEqual(track.midX, 306, accuracy: 0.01, "in the middle of the page")
            XCTAssertGreaterThan(track.minX, leftEnds[0] + 8)
            XCTAssertLessThan(track.maxX, rights[0].x - 8)
        }
        let ticks = rects(page).filter { $0.rect.size == PDFStyle.dialTick }.map(\.rect)
        XCTAssertEqual(ticks.count, 4, "a middle mark on each track")
        for tick in ticks { XCTAssertEqual(tick.midX, 306, accuracy: 0.01) }
        XCTAssertGreaterThanOrEqual(lefts.map(\.x).min() ?? 0, margin - 0.01)
        XCTAssertLessThanOrEqual(rights.map { $0.x + fonts.width($0.text, $0.role) }.max() ?? 0, 612 - margin + 0.01)
    }

    func testTheSideItLeansToIsStrongAndTheOtherIsQuiet() throws {
        let shown = texts(PDFComposer.layout(document([.dials(dials, name: "Sam")]), page: .letter))
        XCTAssertEqual(try first(shown, "Answer first").role, .bodyStrong)
        XCTAssertEqual(try first(shown, "Answer first").color, PDFStyle.ink)
        XCTAssertEqual(try first(shown, "Path first").role, .body)
        XCTAssertEqual(try first(shown, "Path first").color, PDFStyle.secondary)
        XCTAssertEqual(try first(shown, "Takes time").role, .bodyStrong)
        XCTAssertEqual(try first(shown, "Decides in the room").color, PDFStyle.secondary)
        // In the middle: both words plain. Not known: both quiet.
        XCTAssertEqual(try first(shown, "Big picture").role, .body)
        XCTAssertEqual(try first(shown, "Detail").color, PDFStyle.ink)
        XCTAssertEqual(try first(shown, "Short turns").color, PDFStyle.secondary)
        XCTAssertEqual(try first(shown, "Long turns").color, PDFStyle.secondary)
        XCTAssertEqual(try first(shown, "Long turns").role, .body)
    }

    func testADotAtThePersonsPlaceARingAtTheOwnersAndNoDotWhenNotKnown() throws {
        let page = PDFComposer.layout(document([.dials(dials, name: "Sam")]), page: .letter).pages[0]
        let tracks = rects(page).filter { $0.rect.height == PDFStyle.dialTrack && $0.rect.width > 100 }.map(\.rect).sorted { $0.minY < $1.minY }
        let dots = circles(page).filter { $0.rect.width == PDFStyle.dialDot }.map(\.rect).sorted { $0.minY < $1.minY }
        XCTAssertEqual(dots.count, 3, "one dot for each dial with a value")
        guard tracks.count == 4, dots.count == 3 else { return }
        XCTAssertEqual(dots[0].midX, tracks[0].minX + tracks[0].width * 0.15, accuracy: 0.01)
        XCTAssertEqual(dots[0].midY, tracks[0].midY, accuracy: 0.01)
        XCTAssertEqual(dots[1].midX, tracks[1].minX + tracks[1].width * 0.8, accuracy: 0.01)
        XCTAssertEqual(dots[2].midY, tracks[3].midY, accuracy: 0.01, "the third dial has none")
        let owners = rings(page).filter { $0.width == PDFStyle.dialRing }.sorted { $0.minY < $1.minY }
        XCTAssertEqual(owners.count, 2, "one ring for each dial with the owner's place")
        guard owners.count == 2 else { return }
        XCTAssertEqual(owners[0].midX, tracks[0].minX + tracks[0].width * 0.75, accuracy: 0.01)
        XCTAssertEqual(owners[1].midX, tracks[1].minX + tracks[1].width * 0.2, accuracy: 0.01)
        XCTAssertEqual(owners[1].midY, tracks[1].midY, accuracy: 0.01)
    }

    func testTheLegendNamesTheMarksAndSaysWhatNoDotMeans() throws {
        let page = PDFComposer.layout(document([.dials(dials, name: "Sam")]), page: .letter).pages[0]
        let shown = texts(page)
        let sam = try first(shown, "Sam"), you = try first(shown, "You"), note = try first(shown, "No dot: not known yet")
        XCTAssertEqual(sam.role, .note)
        XCTAssertEqual(sam.baseline, you.baseline)
        XCTAssertEqual(you.baseline, note.baseline)
        XCTAssertLessThan(sam.x, you.x)
        XCTAssertLessThan(you.x, note.x)
        XCTAssertGreaterThan(sam.baseline, try first(shown, "Big picture").baseline, "under the group")
        XCTAssertTrue(circles(page).contains { $0.rect.width < PDFStyle.dialDot && $0.rect.maxX < sam.x && $0.rect.maxX > sam.x - 8 }, "a dot before the name")
        XCTAssertTrue(rings(page).contains { $0.width < PDFStyle.dialRing && $0.maxX < you.x && $0.maxX > you.x - 8 }, "a ring before You")

        // No owner's place: no legend of marks. Every dial known: no note.
        let alone = [ExportDial(left: "Answer first", right: "Path first", value: 0.2, leans: .left)]
        let bare = texts(PDFComposer.layout(document([.dials(alone, name: "Sam")]), page: .letter))
        XCTAssertFalse(bare.contains { $0.text == "Sam" || $0.text == "You" || $0.text.hasPrefix("No dot") })
        XCTAssertEqual(ExportBlock.dials(alone, name: "Sam").allText, ["Answer first", "Path first"])
        XCTAssertEqual(ExportBlock.dials(dials, name: "Sam").allText.suffix(3), ["Sam", "You", "No dot: not known yet"])
    }

    func testDialRowsAreNeverLeftAloneAtTheFootOrTheHead() {
        let six = (0..<6).map { ExportDial(left: "Left \($0)", right: "Right \($0)", value: Double($0) / 5, owner: 0.5, leans: .left) }
        var split = false
        for words in stride(from: 300, to: 560, by: 5) {
            let layout = PDFComposer.layout(document([.text(paragraph(words), .body), .dials(six + [ExportDial(left: "A", right: "B", value: nil)], name: "Sam")]),
                                            page: .letter)
            let counts = layout.pages.map { page in texts(page).filter { $0.block == 1 && ($0.text.hasPrefix("Left") || $0.text == "A") }.count }
            split = split || counts.filter { $0 > 0 }.count > 1
            for rows in counts { XCTAssertTrue(rows == 0 || rows >= 2, "one dial alone after \(words) words: \(counts)") }
            for page in layout.pages where texts(page).contains(where: { $0.text.hasPrefix("No dot") }) {
                XCTAssertTrue(texts(page).contains { $0.block == 1 && $0.text == "A" }, "the legend stays with its rows")
            }
        }
        XCTAssertTrue(split, "the rows went over a page end")
    }

    // MARK: You and them

    private let pairs = [ExportPair(differs: true, text: "You open with the path. Sam wants the answer first.",
                                    tip: "Say the answer in your first sentence, then the reasons."),
                         ExportPair(differs: false, text: "You both say no plainly.", tip: "A direct objection is safe here."),
                         ExportPair(differs: true, text: "You decide in the room. Sam asks for time.")]

    func testEachPairHasItsMarkItsTextAndItsTipUnderIt() throws {
        let page = PDFComposer.layout(document([.section("You and Sam"), .pairs(pairs)]), page: .letter).pages[0]
        let shown = texts(page)
        let text = try first(shown, "You open with the path. Sam wants the answer first.")
        let tip = try first(shown, "Say the answer in your first sentence, then the reasons.")
        XCTAssertEqual(text.role, .body)
        XCTAssertEqual(tip.role, .secondary)
        XCTAssertEqual(tip.x, text.x)
        XCTAssertGreaterThan(tip.baseline, text.baseline)
        XCTAssertLessThan(tip.baseline - text.baseline, 16, "the tip right under its sentence")
        let boxes = rects(page).filter { $0.rect.width == PDFStyle.pairMark && $0.rect.height == PDFStyle.pairMark }.sorted { $0.rect.minY < $1.rect.minY }
        XCTAssertEqual(boxes.count, 3)
        guard boxes.count == 3 else { return }
        for box in boxes {
            XCTAssertEqual(box.rect.minX, margin)
            XCTAssertLessThan(box.rect.maxX, text.x)
        }
        XCTAssertEqual(boxes[0].color, boxes[2].color)
        XCTAssertNotEqual(boxes[0].color, boxes[1].color, "differs and matches are two tints")
        // "Is not" has a stroke more than "is".
        func strokes(_ box: CGRect) -> Int { paths(page).filter { $0.allSatisfy { box.contains($0) } }.count }
        XCTAssertEqual(strokes(boxes[0].rect), 3)
        XCTAssertEqual(strokes(boxes[1].rect), 2)
        XCTAssertEqual(strokes(boxes[2].rect), 3)
        XCTAssertFalse(shown.contains { $0.text == "≠" || $0.text == "=" }, "the sign is drawn, not typed")
    }

    func testPairsAreNeverCutAndNeverLeftAlone() {
        let many = (0..<5).map { ExportPair(differs: $0 % 2 == 0, text: "Pair \($0) " + paragraph(22), tip: "Tip \($0) " + paragraph(10)) }
        var split = false
        for words in stride(from: 300, to: 560, by: 5) {
            let layout = PDFComposer.layout(document([.text(paragraph(words), .body), .pairs(many)]), page: .letter)
            let counts = layout.pages.map { page in texts(page).filter { $0.text.hasPrefix("Pair ") }.count }
            split = split || counts.filter { $0 > 0 }.count > 1
            for rows in counts { XCTAssertTrue(rows == 0 || rows >= 2, "one pair alone after \(words) words: \(counts)") }
            for i in 0..<5 {
                let text = layout.pages.firstIndex { texts($0).contains { $0.text.hasPrefix("Pair \(i) ") } }
                let tip = layout.pages.firstIndex { texts($0).contains { $0.text.hasPrefix("Tip \(i) ") } }
                XCTAssertEqual(text, tip, "pair \(i) is cut after \(words) words")
            }
        }
        XCTAssertTrue(split)
    }

    func testTheSplitIsOneBarInTwoTonesWithItsLabels() throws {
        let split = ExportSplit(left: 0.32, right: 0.59, leftLabel: "You 32%", rightLabel: "Sam 59%", caption: "Of the talk in your 1:1s")
        let page = PDFComposer.layout(document([.split(split)]), page: .letter).pages[0]
        let width: CGFloat = 612 - margin * 2
        let bars = rects(page).filter { $0.rect.height == PDFStyle.splitBar }
        let track = try XCTUnwrap(bars.first { $0.color == PDFStyle.fill }?.rect)
        XCTAssertEqual(track.width, width, accuracy: 0.01)
        // The owner's share from the left, the person's right after it, and what is left of the whole at the end.
        let owner = bars.filter { $0.color == PDFStyle.splitOwner }.map(\.rect)
        XCTAssertEqual(owner.map(\.minX).min() ?? 0, margin, accuracy: 0.01)
        XCTAssertEqual(owner.map(\.maxX).max() ?? 0, margin + width * 0.32, accuracy: 0.01)
        let person = try XCTUnwrap(bars.first { $0.color == PDFStyle.accent }?.rect)
        XCTAssertEqual(person.maxX, margin + width * 0.91, accuracy: 0.01)
        XCTAssertLessThan(person.maxX, track.maxX - 20, "the others' share stays empty at the end")
        let seam = try XCTUnwrap(bars.first { $0.color == PDFStyle.paper }?.rect, "a seam of paper keeps the two tones apart")
        XCTAssertEqual(seam.minX, margin + width * 0.32, accuracy: 0.01)
        XCTAssertEqual(seam.width, PDFStyle.splitSeam, accuracy: 0.01)
        // The seam is drawn last, over both tones.
        XCTAssertEqual(bars.last?.color, PDFStyle.paper)
        let shown = texts(page)
        let fonts = PDFFonts()
        let you = try first(shown, "You 32%"), sam = try first(shown, "Sam 59%"), caption = try first(shown, "Of the talk in your 1:1s")
        XCTAssertEqual(you.x, margin)
        XCTAssertEqual(sam.x + fonts.width(sam.text, sam.role), margin + width, accuracy: 0.01)
        XCTAssertEqual(sam.color, PDFStyle.accent, "each label in its share's tone")
        XCTAssertLessThan(you.baseline, track.minY)
        XCTAssertGreaterThan(caption.baseline, track.maxY)
        XCTAssertEqual(caption.role, .note)
    }

    func testSharesPastTheWholeShrinkAndOneShareAloneHasNoSeam() throws {
        let over = ExportSplit(left: 0.8, right: 0.8, leftLabel: "You", rightLabel: "Sam")
        XCTAssertEqual(over.left, 0.5, accuracy: 0.0001)
        XCTAssertEqual(over.right, 0.5, accuracy: 0.0001)
        let width: CGFloat = 612 - margin * 2
        let page = PDFComposer.layout(document([.split(over)]), page: .letter).pages[0]
        let bars = rects(page).filter { $0.rect.height == PDFStyle.splitBar }
        XCTAssertEqual(try XCTUnwrap(bars.first { $0.color == PDFStyle.accent }?.rect).maxX, margin + width, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(bars.first { $0.color == PDFStyle.paper }?.rect).minX, margin + width / 2, accuracy: 0.01)
        XCTAssertEqual(ExportSplit(left: .nan, right: -1, leftLabel: "You", rightLabel: "Sam").allText, [])

        for alone in [ExportSplit(left: 0.4, right: 0, leftLabel: "You", rightLabel: "Sam"), ExportSplit(left: 0, right: 0.4, leftLabel: "You", rightLabel: "Sam")] {
            let bars = rects(PDFComposer.layout(document([.split(alone)]), page: .letter).pages[0]).filter { $0.rect.height == PDFStyle.splitBar }
            XCTAssertEqual(bars.count, 2, "the track and the one share")
            XCTAssertEqual(bars.last?.rect.minX ?? 0, margin, accuracy: 0.01)
            XCTAssertEqual(bars.last?.rect.width ?? 0, width * 0.4, accuracy: 0.01)
        }
    }

    // MARK: Phrases

    private let phrases = [ExportPhrase("net-net", count: 41, weight: 1),
                           ExportPhrase("what's the ask", count: 23, weight: 2),
                           ExportPhrase("walk me through", count: 19, weight: 2),
                           ExportPhrase("at the end of the day", count: 14, weight: 3),
                           ExportPhrase("show me the delta", count: 11, weight: 3),
                           ExportPhrase("fair enough", count: 9, weight: 3)]

    func testPhrasesAreQuotedChipsWithTheirCountsInThreeSizes() throws {
        let page = PDFComposer.layout(document([.phrases(phrases)]), page: .letter).pages[0]
        let shown = texts(page)
        let fonts = PDFFonts()
        XCTAssertNotNil(shown.first { $0.text == "\u{201C}net-net\u{201D}" })
        let count = try first(shown, "41×")
        XCTAssertEqual(count.color, PDFStyle.secondary)
        var sizes: [Int: CGFloat] = [:]
        for t in shown { if case .phrase(let w) = t.role { sizes[w] = t.role.spec.size } }
        XCTAssertEqual(sizes.count, 3)
        XCTAssertGreaterThan(try XCTUnwrap(sizes[1]), try XCTUnwrap(sizes[2]))
        XCTAssertGreaterThan(try XCTUnwrap(sizes[2]), try XCTUnwrap(sizes[3]))
        // Each phrase and its count inside its own chip, on one baseline, and every chip inside the column.
        let chips = rects(page).map(\.rect).filter { $0.height > 12 && $0.height < 30 }
        XCTAssertEqual(chips.count, phrases.count)
        for chip in chips {
            XCTAssertGreaterThanOrEqual(chip.minX, margin)
            XCTAssertLessThanOrEqual(chip.maxX, 612 - margin + 0.01)
            XCTAssertEqual(chips.filter { $0 != chip && $0.intersects(chip) }.count, 0, "chips never touch")
        }
        for phrase in phrases {
            let text = try first(shown, phrase.quoted), number = try first(shown, phrase.countText)
            let chip = try XCTUnwrap(chips.first { $0.minX < text.x && $0.maxX > text.x && $0.minY < text.baseline && $0.maxY > text.baseline }, phrase.text)
            XCTAssertEqual(number.baseline, text.baseline, accuracy: 0.01)
            XCTAssertGreaterThan(number.x, text.x + fonts.width(text.text, text.role))
            XCTAssertLessThan(number.x + fonts.width(number.text, number.role), chip.maxX - 4)
            // As much room over the text's capitals as under its baseline, to a point.
            let cap = fonts.metrics(text.role).capHeight
            XCTAssertEqual(text.baseline - cap - chip.minY, chip.maxY - text.baseline, accuracy: 1.5, phrase.text)
        }
    }

    func testManyPhrasesWrapAndAChipIsNeverCut() throws {
        let many = (0..<30).map { ExportPhrase("phrase number \($0)", count: 30 - $0, weight: 1 + $0 % 3) }
        let layout = PDFComposer.layout(document([.phrases(many)]), page: .letter)
        let chips = layout.pages.flatMap(rects).map(\.rect).filter { $0.height > 12 && $0.height < 30 }
        XCTAssertEqual(chips.count, 30)
        XCTAssertGreaterThan(Set(chips.map { $0.midY.rounded() }).count, 3, "they wrap")
        for chip in chips { XCTAssertLessThanOrEqual(chip.maxX, 612 - margin + 0.01) }
        let long = ExportPhrase(String(repeating: "word ", count: 60), count: 6)
        let one = texts(PDFComposer.layout(document([.phrases([long])]), page: .letter))
        XCTAssertTrue(one.contains { $0.text.hasPrefix("\u{201C}word") && $0.text.hasSuffix("…\u{201D}") }, "a phrase longer than the column is cut inside its quotes")
        XCTAssertNotNil(one.first { $0.text == "6×" })
    }

    // MARK: Every new block

    func testEveryNewBlockOnEmptyInputDrawsNothing() {
        let empty: [ExportBlock] = [.hero(ExportHero(name: "")), .hero(ExportHero(name: "", archetype: "The Auditor", figures: [ExportTile("3", "meetings")])),
                                    .dials([], name: "Sam"), .phrases([]), .phrases([ExportPhrase("", count: 3)]),
                                    .weeks(ExportWeeks(counts: [])), .weeks(ExportWeeks(counts: [], state: "In rhythm", facts: [ExportFact("first met", "Mar 2025")])),
                                    .pairs([]), .pairs([ExportPair(differs: true, text: "", tip: "A tip alone")]),
                                    .split(ExportSplit(left: 0, right: 0, leftLabel: "You 0%", rightLabel: "Sam 0%", caption: "Of the talk")),
                                    .read(ExportRead()), .read(ExportRead(headline: " ", sections: [ExportRead.Section("How Sam thinks", points: [])]))]
        let bare = PDFComposer.layout(document([.text("x", .body)]), page: .a4)
        for block in empty {
            let layout = PDFComposer.layout(document([.text("x", .body), block]), page: .a4)
            XCTAssertEqual(layout, bare, "\(block)")
            XCTAssertEqual(block.allText, [], "\(block)")
            XCTAssertEqual(PDFComposer.pageCount(PDFComposer.data(document([block, .text("x", .body)]), page: .a4)), 1, "\(block)")
        }
    }

    private var everyBlock: [ExportBlock] {
        [.hero(Self.fullHero), .section("Pulse"), .weeks(weeks), .section("The coach’s read"), .read(read), .section("Style"), .dials(dials, name: "Sam"),
         .section("You and Sam"), .pairs(pairs),
         .split(ExportSplit(left: 0.32, right: 0.59, leftLabel: "You 32%", rightLabel: "Sam 59%", caption: "Of the talk in your 1:1s")),
         .section("Signature phrases"), .phrases(phrases)]
    }

    func testTheNewBlocksTextIsDrawnInOrderInsideTheMargins() {
        for page in [ExportPage.letter, .a4] {
            let doc = document(everyBlock)
            let layout = PDFComposer.layout(doc, page: page)
            for (index, block) in doc.blocks.enumerated() {
                let text = drawn(layout, block: index)
                var cursor = text.startIndex
                for string in block.allText where !squeezed(string).isEmpty {
                    guard let found = text.range(of: squeezed(string), range: cursor..<text.endIndex) else {
                        XCTFail("block \(index) is missing or out of order: \(string)")
                        break
                    }
                    cursor = found.upperBound
                }
            }
            let fonts = PDFFonts()
            for laid in layout.pages {
                for case .text(let text, let role, let x, let baseline, _, _) in laid.content {
                    XCTAssertGreaterThan(baseline, PDFStyle.marginTop, text)
                    XCTAssertLessThanOrEqual(baseline, page.size.height - PDFStyle.marginBottom, text)
                    XCTAssertGreaterThanOrEqual(x, margin - 0.01, text)
                    XCTAssertLessThanOrEqual(x + fonts.width(text, role), page.size.width - margin + 0.5, text)
                }
            }
            XCTAssertFalse(String(decoding: PDFComposer.data(doc, page: page), as: UTF8.self).contains("Mossad"))
        }
    }

    func testANewBlockAfterAnotherBlockOfItsSectionHasTheBlockGap() {
        let kinds: [ExportBlock] = [.weeks(weeks), .read(read), .dials(dials, name: "Sam"), .pairs(pairs),
                                    .split(ExportSplit(left: 0.3, right: 0.6, leftLabel: "You", rightLabel: "Sam")), .phrases(phrases)]
        for before in [ExportBlock.text("A line", .body), .tiles([ExportTile("4", "Open")]), .pairs(pairs)] {
            for kind in kinds {
                var layout = PDFBlockLayout(fonts: PDFFonts(), left: 56, width: 500)
                layout.add(.section("Section"), index: 0)
                layout.add(before, index: 1)
                let start = layout.slices.count
                layout.add(kind, index: 2)
                XCTAssertGreaterThan(layout.slices.count, start, "\(kind)")
                guard start < layout.slices.count else { continue }
                XCTAssertEqual(layout.slices[start].gap, PDFStyle.betweenBlocks, "\(before) then \(kind)")
            }
        }
        // Right under a section's label, each one sits as close as any content does.
        for kind in kinds {
            var layout = PDFBlockLayout(fonts: PDFFonts(), left: 56, width: 500)
            layout.add(.section("Section"), index: 0)
            layout.add(kind, index: 1)
            XCTAssertEqual(layout.slices[1].gap, PDFStyle.labelToContent, "\(kind)")
            XCTAssertFalse(layout.slices[1].breakable, "a label never stands alone over \(kind)")
        }
    }
}
