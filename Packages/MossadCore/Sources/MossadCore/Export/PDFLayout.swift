import CoreGraphics
import Foundation

/// One thing to draw, in points from the page's top left corner.
enum PDFMark: Equatable, Sendable {
    /// A line of text at its baseline. `block` is the index of the document's block it came from, for tests.
    case text(String, PDFRole, x: CGFloat, baseline: CGFloat, color: PDFColor, block: Int?)
    case rect(CGRect, PDFColor, radius: CGFloat)
    case circle(CGRect, PDFColor)
    case box(CGRect, PDFColor, width: CGFloat)
    case path([CGPoint], PDFColor, width: CGFloat)
    case check(CGRect, PDFColor)
    /// A circle's outline over a white disc, so what is under it does not show through.
    case ring(CGRect, PDFColor, width: CGFloat)

    func moved(by dx: CGFloat, _ dy: CGFloat) -> PDFMark {
        switch self {
        case .text(let text, let role, let x, let baseline, let color, let block):
            .text(text, role, x: x + dx, baseline: baseline + dy, color: color, block: block)
        case .rect(let rect, let color, let radius): .rect(rect.offsetBy(dx: dx, dy: dy), color, radius: radius)
        case .circle(let rect, let color): .circle(rect.offsetBy(dx: dx, dy: dy), color)
        case .box(let rect, let color, let width): .box(rect.offsetBy(dx: dx, dy: dy), color, width: width)
        case .path(let points, let color, let width):
            .path(points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, color, width: width)
        case .check(let rect, let color): .check(rect.offsetBy(dx: dx, dy: dy), color)
        case .ring(let rect, let color, let width): .ring(rect.offsetBy(dx: dx, dy: dy), color, width: width)
        }
    }

    var text: String? {
        if case .text(let text, _, _, _, _, _) = self { return text }
        return nil
    }

    var role: PDFRole? {
        if case .text(_, let role, _, _, _, _) = self { return role }
        return nil
    }

    var block: Int? {
        if case .text(_, _, _, _, _, let block) = self { return block }
        return nil
    }
}

/// The smallest piece the pages are cut between: a line of text, a table row, a row of tiles, a chart.
struct PDFSlice {
    enum Kind: Equatable { case header, sectionLabel, label, content }

    var height: CGFloat
    /// The gap above it, dropped at the top of a page.
    var gap: CGFloat = 0
    var marks: [PDFMark] = []
    /// Whether a page may end just before it.
    var breakable = true
    /// Whether a page may end just before it when the run it is in is taller than a page.
    var fallback = false
    var forcesBreak = false
    var kind: Kind = .content
    /// The table header to draw again above it when it starts a page.
    var tableHeader: Int?
    /// The card it is drawn in.
    var card: Int?
}

struct PDFLayoutPage: Equatable, Sendable {
    var marks: [PDFMark]

    /// The text marks of the page's content, the footer left out.
    var content: [PDFMark] { marks.filter { $0.role != nil && $0.role != .footer } }
}

struct PDFLayout: Equatable, Sendable {
    var size: CGSize
    var pages: [PDFLayoutPage]

    var footers: [String] {
        pages.map { page in page.marks.filter { $0.role == .footer }.compactMap(\.text).joined(separator: " ") }
    }
}

/// Cuts slices into pages: the last place a page may end that still fits, and a forced cut only for a run that is
/// taller than a whole page.
struct PDFPaginator {
    var slices: [PDFSlice]
    var headers: [PDFSlice]
    var top: CGFloat
    var bottom: CGFloat
    var width: CGFloat

    private var inset: CGFloat { PDFStyle.cardPadding }
    private var room: CGFloat { bottom - top }

    func pages() -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start = 0
        while start < slices.count {
            let end = pageEnd(from: start)
            out.append(start..<end)
            start = end
        }
        return out.isEmpty ? [0..<0] : out
    }

    private func opening(_ index: Int) -> CGFloat {
        var y: CGFloat = 0
        let slice = slices[index]
        if let header = slice.tableHeader { y += headers[header].height }
        if slice.card != nil, index > 0, slices[index - 1].card == slice.card { y += inset }
        return y
    }

    private func startsCard(_ index: Int) -> Bool {
        slices[index].card != nil && (index == 0 || slices[index - 1].card != slices[index].card)
    }

    private func endsCard(_ index: Int) -> Bool {
        slices[index].card != nil && (index + 1 == slices.count || slices[index + 1].card != slices[index].card)
    }

    /// The height a slice takes after the one before it, with its gap and its card's padding.
    private func step(_ index: Int, first: Bool) -> (needed: CGFloat, advance: CGFloat) {
        let slice = slices[index]
        let gap = first ? 0 : slice.gap
        let lead = startsCard(index) ? inset : 0
        let reserve = slice.card != nil ? inset : 0
        return (gap + lead + slice.height + reserve, gap + lead + slice.height + (endsCard(index) ? inset : 0))
    }

    private func pageEnd(from start: Int) -> Int {
        var y = opening(start)
        var index = start
        while index < slices.count {
            if index > start, slices[index].forcesBreak { return index }
            let (needed, advance) = step(index, first: index == start)
            if y + needed > room, index > start {
                let candidates = (start + 1)...index
                if let cut = candidates.last(where: { slices[$0].breakable }), !runIsTooTall(from: cut) { return cut }
                return candidates.last(where: { slices[$0].fallback }) ?? index
            }
            y += advance
            index += 1
        }
        return index
    }

    /// A run that cannot be cut and does not fit on an empty page: it is cut where it must, not moved.
    private func runIsTooTall(from start: Int) -> Bool {
        var y = opening(start)
        var index = start
        while index < slices.count {
            if index > start, slices[index].breakable || slices[index].forcesBreak { return false }
            y += step(index, first: index == start).needed
            if y > room { return true }
            y -= slices[index].card != nil ? inset : 0
            if endsCard(index) { y += inset }
            index += 1
        }
        return false
    }

    /// The marks of each page, in page coordinates, with a card's tint under its content.
    func place(_ ranges: [Range<Int>]) -> [[PDFMark]] {
        ranges.map { range in
            var marks: [PDFMark] = []
            var y = top
            guard let first = range.first else { return marks }
            if let header = slices[first].tableHeader {
                marks += headers[header].marks.map { $0.moved(by: 0, y) }
                y += headers[header].height
            }
            var cardStart: (index: Int, top: CGFloat)?
            if slices[first].card != nil, !startsCard(first) {
                cardStart = (marks.count, y)
                y += inset
            }
            for index in range {
                let slice = slices[index]
                if index != first { y += slice.gap }
                if startsCard(index) {
                    cardStart = (marks.count, y)
                    y += inset
                }
                marks += slice.marks.map { $0.moved(by: 0, y) }
                y += slice.height
                if let card = cardStart, slice.card != nil, endsCard(index) || index == range.last {
                    y += inset
                    let box = CGRect(x: PDFStyle.marginX, y: card.top, width: width, height: y - card.top)
                    marks.insert(.rect(box, PDFStyle.accentTint, radius: PDFStyle.cardRadius), at: card.index)
                    cardStart = nil
                }
            }
            return marks
        }
    }
}
