import CoreGraphics
import Foundation

/// Turns the header and the blocks into slices: marks with x on the page and y from the slice's top.
struct PDFBlockLayout {
    enum Last { case start, header, sectionLabel, subsection, text, other, cardStart }

    let fonts: PDFFonts
    private(set) var left: CGFloat
    private(set) var width: CGFloat
    private(set) var slices: [PDFSlice] = []
    private(set) var headers: [PDFSlice] = []

    var last: Last = .start
    private var cardGap: CGFloat = 0
    private var card: Int?
    private var cards = 0
    private var block: Int?
    private var pendingBreak = false
    /// A line that says what the next block is waits above it.
    private var captioned = false
    /// The label that waits above the next block, and the text of the paragraph before it.
    private enum Label { case section(String), subsection(String), caption(String) }
    private var label: Label?
    private var paragraphText = ""
    private var groups = 0
    /// The document's eyebrow, drawn by a hero that takes the header's place.
    var heroEyebrow: String?

    init(fonts: PDFFonts, left: CGFloat, width: CGFloat) {
        self.fonts = fonts
        self.left = left
        self.width = width
    }

    // MARK: Gaps and breaks

    enum Next { case section, subsection, text, rows }

    func gap(_ next: Next) -> CGFloat {
        switch last {
        case .start: return 0
        case .cardStart: return cardGap
        case .header: return PDFStyle.afterHeader
        case .sectionLabel: return PDFStyle.labelToContent
        case .subsection: return PDFStyle.subsectionToContent
        case .text where next == .text: return PDFStyle.betweenParagraphs
        default: return next == .section ? PDFStyle.beforeSection : PDFStyle.betweenBlocks
        }
    }

    /// A page may end before the block only when no label waits above it.
    var opens: Bool { !captioned && last != .sectionLabel && last != .subsection && last != .cardStart }

    /// The block just added says what the next one is, as "Your talk share" over its bars: no page ends between the two.
    mutating func holdNext() {
        captioned = !slices.isEmpty
        if captioned { label = .caption(paragraphText) }
    }

    mutating func append(_ new: [PDFSlice], gap: CGFloat) {
        guard !new.isEmpty else { return }
        var new = new
        new[0].gap = gap
        captioned = false
        label = nil
        if pendingBreak {
            new[0].forcesBreak = true
            pendingBreak = false
        }
        if let card {
            // A card does not split: it is cut between its own lines only when it is taller than a page.
            for i in new.indices {
                new[i].card = card
                new[i].fallback = new[i].breakable
                new[i].breakable = false
            }
        }
        slices += new
    }

    /// Lines of text where a page may end between them, never with one line alone at the foot or the head.
    private func keepLines(_ lines: inout [PDFSlice], opening: Bool) {
        let count = lines.count
        for i in lines.indices { lines[i].breakable = i == 0 ? opening : (i >= 2 && count - i >= 2) }
    }

    /// Rows of a group: a page may end before row `index` only when `keep` rows or more stay on each side.
    func keepsRows(_ index: Int, of count: Int, _ keep: Int = 2) -> Bool {
        index >= keep && count - index >= keep
    }

    // MARK: Text

    func mark(_ text: String, _ role: PDFRole, x: CGFloat, baseline: CGFloat, color: PDFColor? = nil) -> PDFMark {
        .text(text, role, x: x, baseline: baseline, color: color ?? role.spec.color, block: block)
    }

    /// One slice per line.
    func lines(_ text: String, _ role: PDFRole, x: CGFloat, width: CGFloat, color: PDFColor? = nil) -> [PDFSlice] {
        let height = fonts.lineHeight(role)
        let baseline = fonts.baseline(role)
        return fonts.wrap(text, role, width: width).map { line in
            PDFSlice(height: height, marks: line.isEmpty ? [] : [mark(line, role, x: x, baseline: baseline, color: color)])
        }
    }

    /// Lines stacked in one piece, with the height they take.
    func stack(_ text: String, _ role: PDFRole, x: CGFloat, top: CGFloat, width: CGFloat,
                       color: PDFColor? = nil, trailing: Bool = false) -> (marks: [PDFMark], height: CGFloat) {
        let height = fonts.lineHeight(role)
        let baseline = fonts.baseline(role)
        var marks: [PDFMark] = []
        let wrapped = fonts.wrap(text, role, width: width)
        for (i, line) in wrapped.enumerated() where !line.isEmpty {
            let lineX = trailing ? x + width - fonts.width(line, role) : x
            marks.append(mark(line, role, x: lineX, baseline: top + CGFloat(i) * height + baseline, color: color))
        }
        return (marks, CGFloat(wrapped.count) * height)
    }

    // MARK: Header

    mutating func header(_ document: ExportDocument) {
        block = nil
        if document.leadsWithHero {
            heroEyebrow = document.eyebrow
            return
        }
        let hasMonogram = !(document.monogram ?? "").isEmpty
        let textX = left + (hasMonogram ? PDFStyle.monogram + PDFStyle.monogramGap : 0)
        let textWidth = width - (textX - left)
        var marks: [PDFMark] = []
        var y: CGFloat = 0
        if !document.eyebrow.isEmpty {
            let eyebrow = fonts.truncate(document.eyebrow, .eyebrow, width: textWidth)
            marks.append(mark(eyebrow, .eyebrow, x: textX, baseline: fonts.baseline(.eyebrow)))
            y += fonts.lineHeight(.eyebrow) + PDFStyle.eyebrowToTitle
        }
        // The title's line box holds space above its capitals: take it back so the eyebrow sits close.
        let titleTop = y - (fonts.baseline(.title) - fonts.metrics(.title).capHeight)
        let title = stack(document.title, .title, x: textX, top: titleTop, width: textWidth)
        marks += title.marks
        y = titleTop + title.height
        for (i, line) in document.subtitle.filter({ !$0.isEmpty }).enumerated() {
            if i == 0 { y += PDFStyle.titleToSubtitle }
            let piece = stack(line, .subtitle, x: textX, top: y, width: textWidth)
            marks += piece.marks
            y += piece.height
        }
        var height = y
        if hasMonogram, let monogram = document.monogram {
            let size = PDFStyle.monogram
            let shift = max((size - height) / 2, 0)
            if shift > 0 { marks = marks.map { $0.moved(by: 0, shift) } }
            let top = max((height - size) / 2, 0)
            height = max(height, size)
            let circle = CGRect(x: left, y: top, width: size, height: size)
            let initials = fonts.shown(monogram, .monogram)
            let m = fonts.metrics(.monogram)
            let baseline = top + size / 2 + m.capHeight / 2
            marks.insert(.circle(circle, PDFStyle.accentTint), at: 0)
            marks.append(mark(initials, .monogram, x: left + (size - fonts.width(initials, .monogram)) / 2, baseline: baseline))
        }
        var first = PDFSlice(height: height, marks: marks, kind: .header)
        first.breakable = false
        slices.append(first)
        if !document.tiles.isEmpty {
            var rows = tileRows(document.tiles)
            for i in rows.indices { rows[i].gap = i == 0 ? PDFStyle.headerToTiles : PDFStyle.betweenFigures }
            rows[0].breakable = false
            slices += rows
        }
        last = .header
    }

    // MARK: Blocks

    mutating func add(_ item: ExportBlock, index: Int) {
        block = index
        add(item)
    }

    private mutating func add(_ item: ExportBlock) {
        switch item {
        case .section(let text): section(text)
        case .subsection(let text): subsection(text)
        case .text(let text, let style): paragraph(text, style)
        case .list(let items, let marker): list(items, marker)
        case .facts(let facts): self.facts(facts)
        case .tiles(let tiles): rows(tileRows(tiles))
        case .tags(let tags): rows(tagRows(tags))
        case .bars(let bars): self.bars(bars)
        case .charts(let charts): self.charts(charts)
        case .table(let table): self.table(table)
        case .card(let title, let blocks): self.card(title, blocks)
        case .quote(let quote): self.quote(quote)
        case .transcript(let lines): transcript(lines)
        case .pageBreak: if !slices.isEmpty { pendingBreak = true }
        case .hero(let hero): self.hero(hero)
        case .dials(let dials, let name): self.dials(dials, name: name)
        case .phrases(let phrases): self.phrases(phrases)
        case .weeks(let weeks): self.weeks(weeks)
        case .pairs(let pairs): self.pairs(pairs)
        case .split(let split): self.split(split)
        case .read(let read): self.read(read)
        }
    }

    private func sectionSlice(_ text: String) -> PDFSlice {
        let label = fonts.truncate(text, .sectionLabel, width: width)
        let labelTop = PDFStyle.rule + PDFStyle.ruleToLabel
        var slice = PDFSlice(height: labelTop + fonts.lineHeight(.sectionLabel), kind: .sectionLabel)
        slice.marks = [.rect(CGRect(x: left, y: 0, width: width, height: PDFStyle.rule), PDFStyle.hairline, radius: 0),
                       mark(label, .sectionLabel, x: left, baseline: labelTop + fonts.baseline(.sectionLabel))]
        return slice
    }

    private mutating func section(_ text: String) {
        var slice = sectionSlice(text)
        slice.breakable = opens
        append([slice], gap: gap(.section))
        last = .sectionLabel
        label = .section(text)
    }

    /// The label over rows again for the page they go on to, in its own style, with the gap under it.
    private func continued(_ label: Label, gap: CGFloat) -> PDFSlice {
        var slice: PDFSlice
        switch label {
        case .section(let text):
            slice = sectionSlice(text + Self.continued)
        case .subsection(let text):
            let piece = stack(text + Self.continued, .subsection, x: left, top: 0, width: width)
            slice = PDFSlice(height: piece.height, marks: piece.marks)
        case .caption(let text):
            let piece = stack(text + Self.continued, .secondary, x: left, top: 0, width: width)
            slice = PDFSlice(height: piece.height, marks: piece.marks)
        }
        slice.height += gap
        return slice
    }

    static let continued = ", continued"

    private mutating func subsection(_ text: String, color: PDFColor? = nil) {
        var new = lines(text, .subsection, x: left, width: width, color: color)
        for i in new.indices {
            new[i].kind = .label
            new[i].breakable = i == 0 && opens
        }
        append(new, gap: gap(.subsection))
        last = .subsection
        label = .subsection(text)
    }

    private mutating func paragraph(_ text: String, _ style: ExportTextStyle) {
        let role: PDFRole = switch style {
        case .lead: .lead
        case .body: .body
        case .secondary: .secondary
        case .note: .note
        }
        var new = lines(text, role, x: left, width: width)
        keepLines(&new, opening: opens)
        append(new, gap: gap(.text))
        last = .text
        paragraphText = text
    }

    /// Bars are one figure: a page ends inside it only with this many on each side.
    static let barsOnEachSide = 3

    /// `pairs`: short rows that never stand alone at a page's foot or head; tall rows such as charts may.
    /// `keep`: the rows that stay on each side of a page's end.
    mutating func rows(_ new: [PDFSlice], between: CGFloat = PDFStyle.betweenRows, pairs: Bool = true, keep: Int = 2) {
        guard !new.isEmpty else { return }
        var new = new
        let opening = opens
        let first = gap(.rows)
        let count = new.count
        for i in new.indices {
            if i > 0 { new[i].gap = new[i].gap == 0 ? between : new[i].gap }
            new[i].breakable = i == 0 ? opening : (!pairs || keepsRows(i, of: count, keep))
        }
        append(new, gap: first)
        last = .other
    }

    private mutating func list(_ items: [ExportItem], _ marker: ExportMarker) {
        guard !items.isEmpty else { return }
        var new: [PDFSlice] = []
        let body = fonts.baseline(.body)
        let textX = left + PDFStyle.markerColumn
        for (number, item) in items.enumerated() {
            let trailing = item.trailing.map { fonts.truncate($0, .trailing, width: width / 3) } ?? ""
            let trailingWidth = trailing.isEmpty ? 0 : fonts.width(trailing, .trailing) + PDFStyle.trailingGap
            let textWidth = width - PDFStyle.markerColumn - trailingWidth
            let color: PDFColor? = item.done ? PDFStyle.secondary : nil
            var row = lines(item.text, .body, x: textX, width: textWidth, color: color)
            row[0].marks.insert(contentsOf: markerMarks(marker, number: number + 1, done: item.done, baseline: body), at: 0)
            if let detail = item.detail, !detail.isEmpty {
                var more = lines(detail, .secondary, x: textX, width: textWidth)
                more[0].gap = PDFStyle.detailGap
                row += more
            }
            if !trailing.isEmpty {
                // On the first line, read after the detail; a row is one piece, so it is on the same page.
                let above = row.indices.dropLast().reduce(CGFloat(0)) { $0 + row[$1].height + row[$1 + 1].gap }
                row[row.count - 1].marks.append(mark(trailing, .trailing, x: left + width - fonts.width(trailing, .trailing),
                                                     baseline: body - above))
            }
            for i in row.indices { row[i].breakable = i == 0 && keepsRows(number, of: items.count) }
            if number > 0 { row[0].gap = PDFStyle.betweenRows }
            new += row
        }
        new[0].breakable = opens
        append(new, gap: gap(.rows))
        last = .other
    }

    private func markerMarks(_ marker: ExportMarker, number: Int, done: Bool, baseline: CGFloat) -> [PDFMark] {
        let cap = fonts.metrics(.body).capHeight
        switch marker {
        case .bullet:
            let size: CGFloat = 3.6
            return [.circle(CGRect(x: left + 2, y: baseline - cap / 2 - size / 2, width: size, height: size), PDFStyle.secondary)]
        case .number:
            let text = "\(number)."
            return [mark(text, .trailing, x: left + PDFStyle.markerColumn - 6 - fonts.width(text, .trailing), baseline: baseline,
                         color: PDFStyle.tertiary)]
        case .check:
            let size = PDFStyle.checkBox
            let box = CGRect(x: left + 0.5, y: baseline - cap / 2 - size / 2, width: size, height: size)
            return done ? [.check(box, PDFStyle.done)] : [.box(box, PDFStyle.secondary, width: 0.8)]
        }
    }

    private mutating func facts(_ facts: [ExportFact]) {
        let labelWidth = min(width * PDFStyle.factLabelShare, PDFStyle.factLabelMax)
        let valueX = left + labelWidth + PDFStyle.columnGap
        let valueWidth = width - labelWidth - PDFStyle.columnGap
        // The label's first baseline sits on the value's.
        let shift = fonts.baseline(.body) - fonts.baseline(.secondary)
        let new = facts.map { fact -> PDFSlice in
            let label = stack(fact.label, .secondary, x: left, top: shift, width: labelWidth)
            let value = stack(fact.value, .body, x: valueX, top: 0, width: valueWidth)
            return PDFSlice(height: max(label.height + shift, value.height), marks: label.marks + value.marks)
        }
        rows(new)
    }

    func tileRows(_ tiles: [ExportTile]) -> [PDFSlice] {
        guard !tiles.isEmpty else { return [] }
        let perRow = min(tiles.count, 4)
        let gap = PDFStyle.betweenFigures
        let tileWidth = (width - gap * CGFloat(perRow - 1)) / CGFloat(perRow)
        let inner = tileWidth - PDFStyle.tilePadding * 2
        var out: [PDFSlice] = []
        for start in stride(from: 0, to: tiles.count, by: perRow) {
            let row = Array(tiles[start..<min(start + perRow, tiles.count)])
            let figure = PDFRole.figureValue(figureSize(row.map(\.value), width: inner))
            // A label of two lines moves every value of its row, so the values stand on one line.
            let labelLines = row.map { fonts.wrap($0.label, .figureLabel, width: inner).filter { !$0.isEmpty }.count }.max() ?? 0
            var pieces: [(marks: [PDFMark], height: CGFloat)] = []
            for (i, tile) in row.enumerated() {
                let x = left + CGFloat(i) * (tileWidth + gap) + PDFStyle.tilePadding
                var y = PDFStyle.tilePadding
                var labels: [PDFMark] = []
                let label = fonts.wrap(tile.label, .figureLabel, width: inner)
                for line in label where !line.isEmpty {
                    labels.append(mark(line, .figureLabel, x: x, baseline: y + fonts.baseline(.figureLabel)))
                    y += fonts.lineHeight(.figureLabel) + 4
                }
                y = PDFStyle.tilePadding + CGFloat(labelLines) * (fonts.lineHeight(.figureLabel) + 4)
                y += PDFStyle.tileLabelToValue - 4
                let valueTop = y - (fonts.baseline(figure) - fonts.metrics(figure).capHeight)
                let value = stack(tile.value, figure, x: x, top: valueTop, width: inner)
                // Drawn above the value, read after it: the value is what the tile says.
                var marks = value.marks + labels
                y = valueTop + value.height
                if let note = tile.note, !note.isEmpty {
                    let piece = stack(note, .secondary, x: x, top: y + PDFStyle.tileValueToNote - 3, width: inner)
                    marks += piece.marks
                    y += PDFStyle.tileValueToNote - 3 + piece.height
                }
                pieces.append((marks, y + PDFStyle.tilePadding - 3))
            }
            let height = pieces.map(\.height).max() ?? 0
            var slice = PDFSlice(height: height)
            for (i, piece) in pieces.enumerated() {
                let x = left + CGFloat(i) * (tileWidth + gap)
                slice.marks.append(.rect(CGRect(x: x, y: 0, width: tileWidth, height: height), PDFStyle.fill, radius: PDFStyle.tileRadius))
                slice.marks += piece.marks
            }
            if !out.isEmpty { slice.gap = gap }
            out.append(slice)
        }
        return out
    }

    /// The largest size at which every value of a row is one line; only below the smallest may a value wrap.
    private func figureSize(_ values: [String], width: CGFloat) -> CGFloat {
        var size = PDFStyle.figureSize
        while size > PDFStyle.figureSmallest, values.contains(where: { fonts.width($0, .figureValue(size)) > width }) { size -= 0.5 }
        return size
    }

    private func tagRows(_ tags: [String]) -> [PDFSlice] {
        let height = PDFStyle.chipHeight
        let m = fonts.metrics(.tag)
        let baseline = (height - (m.ascent + m.descent)) / 2 + m.ascent
        var out: [PDFSlice] = []
        var row = PDFSlice(height: height)
        var x: CGFloat = 0
        for tag in tags where !tag.isEmpty {
            let text = fonts.truncate(tag, .tag, width: width - PDFStyle.chipPadding * 2)
            let chip = fonts.width(text, .tag) + PDFStyle.chipPadding * 2
            if x > 0, x + chip > width {
                out.append(row)
                row = PDFSlice(height: height)
                x = 0
            }
            row.marks.append(.rect(CGRect(x: left + x, y: 0, width: chip, height: height), PDFStyle.fill, radius: PDFStyle.chipRadius))
            row.marks.append(mark(text, .tag, x: left + x + PDFStyle.chipPadding, baseline: baseline))
            x += chip + PDFStyle.chipGap
        }
        if !row.marks.isEmpty { out.append(row) }
        return out
    }

    private mutating func bars(_ bars: [ExportBar]) {
        // The value column is as wide as the widest value, up to its share; the track and then the label give way.
        let valueLimit = width * PDFStyle.barValueShare
        let widest = bars.map { fonts.width($0.value, .trailing) }.max() ?? 0
        let valueWidth = min(max(widest, PDFStyle.barValueMin), valueLimit)
        let room = width - valueWidth - PDFStyle.trailingGap - PDFStyle.columnGap
        let labelWidth = max(min(width * PDFStyle.barLabelShare, PDFStyle.barLabelMax, room - PDFStyle.barTrackMin),
                             width * PDFStyle.barLabelMin)
        let trackX = left + labelWidth + PDFStyle.columnGap
        let trackWidth = max(room - labelWidth, PDFStyle.barTrack)
        let lineHeight = fonts.lineHeight(.body)
        var new = bars.map { bar -> PDFSlice in
            let label = stack(bar.label, .body, x: left, top: 0, width: labelWidth)
            let value = fonts.truncate(bar.value, .trailing, width: valueLimit)
            let trackY = (lineHeight - PDFStyle.barTrack) / 2
            var marks = label.marks
            marks.append(.rect(CGRect(x: trackX, y: trackY, width: trackWidth, height: PDFStyle.barTrack), PDFStyle.fill,
                               radius: PDFStyle.barTrack / 2))
            let length = bar.fraction > 0 ? max(trackWidth * bar.fraction, PDFStyle.barTrack) : 0
            if length > 0 {
                marks.append(.rect(CGRect(x: trackX, y: trackY, width: length, height: PDFStyle.barTrack),
                                   bar.strong ? PDFStyle.accent : PDFStyle.bar, radius: PDFStyle.barTrack / 2))
            }
            marks.append(mark(value, .trailing, x: left + width - fonts.width(value, .trailing), baseline: fonts.baseline(.body),
                              color: PDFStyle.ink))
            return PDFSlice(height: max(label.height, lineHeight), marks: marks)
        }
        // The paginator moves the figure whole where that costs little; where it is cut, the label stands again.
        if let label, new.count >= Self.barsOnEachSide * 2 {
            headers.append(continued(label, gap: gap(.rows)))
            for i in new.indices.dropFirst() { new[i].pageHead = headers.count - 1 }
        }
        for i in new.indices { new[i].group = groups }
        groups += 1
        rows(new, keep: Self.barsOnEachSide)
    }

    private mutating func charts(_ charts: [ExportChart]) {
        let single = charts.count == 1
        let chartWidth = single ? width : (width - PDFStyle.chartGap) / 2
        var new: [PDFSlice] = []
        for start in stride(from: 0, to: charts.count, by: 2) {
            var slice = PDFSlice(height: 0)
            for (i, chart) in charts[start..<min(start + 2, charts.count)].enumerated() {
                let x = left + CGFloat(i) * (chartWidth + PDFStyle.chartGap)
                let piece = self.chart(chart, x: x, width: chartWidth)
                slice.marks += piece.marks
                slice.height = max(slice.height, piece.height)
            }
            if !new.isEmpty { slice.gap = PDFStyle.betweenBlocks + 4 }
            new.append(slice)
        }
        rows(new, pairs: false)
    }

    private func chart(_ chart: ExportChart, x: CGFloat, width: CGFloat) -> (marks: [PDFMark], height: CGFloat) {
        var marks: [PDFMark] = []
        let unit = chart.unit ?? ""
        // Only a short unit rides on the axis numbers; a longer one follows the title, so a label never runs into the next chart.
        let axisUnit = unit == "%" || unit.count == 1 ? unit : ""
        let title = stack(chart.title, .subsection, x: x, top: 0, width: width)
        marks += title.marks
        var titleHeight = title.height
        if axisUnit.isEmpty, !unit.isEmpty {
            let lastLine = fonts.wrap(chart.title, .subsection, width: width).last ?? ""
            let after = x + fonts.width(lastLine, .subsection) + PDFStyle.chartUnitGap
            let unitWidth = fonts.width(unit, .secondary)
            let lastBaseline = titleHeight - fonts.lineHeight(.subsection) + fonts.baseline(.subsection)
            if after + unitWidth <= x + width {
                marks.append(mark(unit, .secondary, x: after, baseline: lastBaseline))
            } else {
                let piece = stack(unit, .secondary, x: x, top: titleHeight, width: width)
                marks += piece.marks
                titleHeight += piece.height
            }
        }

        let all = chart.points + chart.line
        let values = all.map(\.value).filter(\.isFinite) + (chart.band.map { [$0.lowerBound, $0.upperBound] } ?? [])
        let highText = values.max().map { format($0, axisUnit) } ?? ""
        let lowText = values.min().map { format($0, axisUnit) } ?? ""
        let gutter = values.isEmpty ? 0 : max(fonts.width(highText, .axis), fonts.width(lowText, .axis)) + PDFStyle.chartAxisToPlot

        let plotTop = titleHeight + PDFStyle.chartTitleToPlot
        let plot = CGRect(x: x + gutter, y: plotTop, width: width - gutter, height: PDFStyle.chartPlot)
        marks.append(.rect(CGRect(x: plot.minX, y: plot.minY, width: plot.width, height: PDFStyle.rule), PDFStyle.hairline, radius: 0))
        marks.append(.rect(CGRect(x: plot.minX, y: plot.maxY - PDFStyle.rule, width: plot.width, height: PDFStyle.rule),
                           PDFStyle.hairline, radius: 0))

        let dates = all.map(\.date)
        var y = plot.maxY
        if let low = values.min(), let high = values.max(), let first = dates.min(), let lastDate = dates.max() {
            // Points sit inside the hairlines, so a dot on the high or the low value is not cut in half.
            let inner = plot.insetBy(dx: 4, dy: 5)
            let span = high - low
            let time = lastDate.timeIntervalSince(first)
            func point(_ p: ExportPoint) -> CGPoint {
                let fx = time > 0 ? p.date.timeIntervalSince(first) / time : 0.5
                let fy = span > 0 ? (p.value - low) / span : 0.5
                return CGPoint(x: inner.minX + inner.width * fx, y: inner.maxY - inner.height * fy)
            }
            if let band = chart.band, span > 0 {
                let top = inner.maxY - inner.height * (band.upperBound - low) / span
                let bottom = inner.maxY - inner.height * (band.lowerBound - low) / span
                marks.append(.rect(CGRect(x: plot.minX, y: top, width: plot.width, height: max(bottom - top, 1)),
                                   PDFStyle.accentTint.opacity(0.12), radius: 0))
            }
            let r = PDFStyle.chartDot
            for p in chart.points where p.value.isFinite {
                let c = point(p)
                marks.append(.circle(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), PDFStyle.dot))
            }
            let line = chart.line.filter(\.value.isFinite).sorted { $0.date < $1.date }.map(point)
            if line.count > 1 { marks.append(.path(line, PDFStyle.accent, width: PDFStyle.chartLine)) }

            let cap = fonts.metrics(.axis).capHeight
            let gutterRight = plot.minX - PDFStyle.chartAxisToPlot
            marks.append(mark(highText, .axis, x: gutterRight - fonts.width(highText, .axis), baseline: inner.minY + cap / 2))
            if span > 0 {
                marks.append(mark(lowText, .axis, x: gutterRight - fonts.width(lowText, .axis), baseline: inner.maxY + cap / 2))
            }
            let axisBaseline = plot.maxY + PDFStyle.chartAxisGap + fonts.baseline(.axis)
            let firstText = day(first, sameYear: Calendar.current.isDate(first, equalTo: lastDate, toGranularity: .year))
            marks.append(mark(firstText, .axis, x: plot.minX, baseline: axisBaseline))
            if time > 0 {
                let lastText = day(lastDate, sameYear: Calendar.current.isDate(first, equalTo: lastDate, toGranularity: .year))
                marks.append(mark(lastText, .axis, x: plot.maxX - fonts.width(lastText, .axis), baseline: axisBaseline))
            }
            y = plot.maxY + PDFStyle.chartAxisGap + fonts.lineHeight(.axis)
        }
        if let caption = chart.caption, !caption.isEmpty {
            let piece = stack(caption, .secondary, x: x, top: y + PDFStyle.chartCaptionGap, width: width)
            marks += piece.marks
            y += PDFStyle.chartCaptionGap + piece.height
        }
        return (marks, y)
    }

    private func format(_ value: Double, _ unit: String) -> String {
        let decimals = abs(value) >= 100 || value.rounded() == value ? 0 : 1
        let number = value.formatted(.number.precision(.fractionLength(decimals)))
        guard !unit.isEmpty else { return number }
        return unit == "%" ? number + unit : number + " " + unit
    }

    private func day(_ date: Date, sameYear: Bool) -> String {
        sameYear ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private mutating func table(_ table: ExportTable) {
        guard !table.columns.isEmpty else { return }
        let count = table.columns.count
        let pads = (0..<count).map { (i: Int) -> CGFloat in
            (i == 0 ? 0 : PDFStyle.tableCellX) + (i == count - 1 ? 0 : PDFStyle.tableCellX)
        }
        let widths = columnWidths(table, pads: pads)
        var xs: [CGFloat] = []
        var x = left
        for w in widths {
            xs.append(x)
            x += w
        }
        func cell(_ i: Int) -> (x: CGFloat, width: CGFloat) {
            (xs[i] + (i == 0 ? 0 : PDFStyle.tableCellX), widths[i] - pads[i])
        }

        // A header that does not fit wraps, never cut; the headers stand on one baseline at their foot.
        let titles = table.columns.indices.map { fonts.wrap(table.columns[$0].title, .tableHeader, width: cell($0).width) }
        let lines = titles.map(\.count).max() ?? 1
        let cap = fonts.lineHeight(.tableHeader)
        let pitch = PDFStyle.tableHeaderPitch
        var header = PDFSlice(height: cap + CGFloat(lines - 1) * pitch + PDFStyle.tableHeaderBelow + PDFStyle.rule)
        for (i, column) in table.columns.enumerated() {
            let c = cell(i)
            for (k, line) in titles[i].enumerated() where !line.isEmpty {
                let tx = column.trailing ? c.x + c.width - fonts.width(line, .tableHeader) : c.x
                let baseline = fonts.baseline(.tableHeader) + CGFloat(lines - titles[i].count + k) * pitch
                header.marks.append(mark(line, .tableHeader, x: tx, baseline: baseline))
            }
        }
        header.marks.append(.rect(CGRect(x: left, y: header.height - PDFStyle.rule, width: width, height: PDFStyle.rule),
                                  PDFStyle.ink.opacity(0.22), radius: 0))
        let headerIndex = headers.count
        headers.append(header)

        var first = header
        first.height += PDFStyle.tableHeaderAbove
        first.marks = header.marks.map { $0.moved(by: 0, PDFStyle.tableHeaderAbove) }
        var new = [first]
        new[0].breakable = opens
        for (r, row) in table.rows.enumerated() {
            var slice = PDFSlice(height: 0)
            var height: CGFloat = 0
            for i in 0..<count {
                let shown = i < row.count ? row[i].shown() : ""
                let c = cell(i)
                let piece = stack(shown, .tableCell, x: c.x, top: PDFStyle.tableRowY, width: c.width, trailing: table.columns[i].trailing)
                slice.marks += piece.marks
                height = max(height, piece.height)
            }
            slice.height = PDFStyle.tableRowY * 2 + height + PDFStyle.rule
            if r < table.rows.count - 1 {
                slice.marks.append(.rect(CGRect(x: left, y: slice.height - PDFStyle.rule, width: width, height: PDFStyle.rule),
                                         PDFStyle.hairline, radius: 0))
            }
            slice.pageHead = headerIndex
            slice.breakable = r > 0 && keepsRows(r, of: table.rows.count)
            new.append(slice)
        }
        append(new, gap: gap(.rows))
        last = .other
    }

    /// Each column's own width first (its header and cells, up to a share of the page), then the room left by weight.
    private func columnWidths(_ table: ExportTable, pads: [CGFloat]) -> [CGFloat] {
        let cap = width * PDFStyle.tableColumnShare
        var least: [CGFloat] = []
        var wanted: [CGFloat] = []
        for (i, column) in table.columns.enumerated() {
            let cells = table.rows.map { i < $0.count ? fonts.width($0[i].shown(), .tableCell) : 0 }.max() ?? 0
            let shown = fonts.shown(column.title, .tableHeader)
            let title = fonts.width(shown, .tableHeader)
            let word = shown.split(separator: " ").map { fonts.width(String($0), .tableHeader) }.max() ?? 0
            // One point of slack: a line exactly as wide as its column can break on a rounding error.
            least.append(min(max(cells, word) + pads[i] + 1, cap))
            wanted.append(min(max(cells, title) + pads[i] + 1, cap))
        }
        let weights = table.columns.map { CGFloat(max($0.weight, 0.01)) }
        if wanted.reduce(0, +) <= width {
            let spare = width - wanted.reduce(0, +)
            let total = weights.reduce(0, +)
            return wanted.indices.map { wanted[$0] + spare * weights[$0] / total }
        }
        if least.reduce(0, +) <= width {
            // Headers wrap before cells do.
            let spare = width - least.reduce(0, +)
            let short = zip(wanted, least).map { $0 - $1 }.reduce(0, +)
            return least.indices.map { least[$0] + (short > 0 ? spare * (wanted[$0] - least[$0]) / short : 0) }
        }
        // Too wide even so: a column narrower than its fair share keeps its width, the others share what is left.
        var out = least
        var open = Set(least.indices)
        var room = width
        while true {
            let fair = room / CGFloat(max(open.count, 1))
            let fits = open.filter { least[$0] <= fair }
            if fits.isEmpty || fits.count == open.count { break }
            for i in fits { room -= least[i] }
            open.subtract(fits)
        }
        for i in open { out[i] = room / CGFloat(open.count) }
        return out
    }

    private mutating func card(_ title: String?, _ blocks: [ExportBlock]) {
        // A card with nothing inside is no card: its title alone would stand over nothing.
        guard !blocks.isEmpty else { return }
        let outer = (left, width, last)
        cardGap = gap(.rows)
        let opening = opens
        card = cards
        cards += 1
        left += PDFStyle.cardPadding
        width -= PDFStyle.cardPadding * 2
        last = .cardStart
        let first = slices.count
        if let title, !title.isEmpty {
            subsection(title, color: PDFStyle.accent)
            last = .subsection
        }
        for item in blocks { add(item) }
        if slices.count > first {
            slices[first].breakable = opening
            slices[first].fallback = opening
        }
        card = nil
        (left, width, _) = outer
        last = .other
    }

    private mutating func quote(_ quote: ExportQuote) {
        let textX = left + PDFStyle.quoteIndent
        let textWidth = width - PDFStyle.quoteIndent
        var new = lines(quote.text, .body, x: textX, width: textWidth)
        let by = [quote.by, quote.at].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if !by.isEmpty {
            var attribution = lines(by, .secondary, x: textX, width: textWidth)
            attribution[0].height += PDFStyle.quoteToBy
            attribution[0].marks = attribution[0].marks.map { $0.moved(by: 0, PDFStyle.quoteToBy) }
            new += attribution
        }
        keepLines(&new, opening: opens)
        if !by.isEmpty, let lastIndex = new.indices.last { new[lastIndex].breakable = false }
        for i in new.indices {
            new[i].marks.insert(.rect(CGRect(x: left, y: 0, width: PDFStyle.quoteRule, height: new[i].height),
                                      PDFStyle.accent.opacity(0.45), radius: 0), at: 0)
        }
        append(new, gap: gap(.rows))
        last = .other
    }

    private mutating func transcript(_ lines: [ExportLine]) {
        guard !lines.isEmpty else { return }
        let textX = left + PDFStyle.timeColumn
        let textWidth = width - PDFStyle.timeColumn
        let body = fonts.baseline(.body)
        var new: [PDFSlice] = []
        for (i, line) in lines.enumerated() {
            let named = i == 0 || lines[i - 1].speaker != line.speaker
            let time = mark(line.time, .time, x: left, baseline: body)
            if named {
                var name = self.lines(line.speaker, .speaker, x: textX, width: textWidth,
                                      color: line.isOwner ? PDFStyle.accent : PDFStyle.ink)
                for j in name.indices { name[j].breakable = j == 0 }
                if i > 0 { name[0].gap = PDFStyle.betweenSpeakers }
                // The time of the entry's first line stands beside the name that opens it.
                name[0].marks.insert(time, at: 0)
                new += name
            }
            var text = self.lines(line.text, .body, x: textX, width: textWidth)
            if !named { text[0].marks.insert(time, at: 0) }
            keepLines(&text, opening: !named)
            if !named { text[0].gap = PDFStyle.betweenRows }
            new += text
        }
        new[0].breakable = opens
        append(new, gap: gap(.rows))
        last = .other
    }
}
