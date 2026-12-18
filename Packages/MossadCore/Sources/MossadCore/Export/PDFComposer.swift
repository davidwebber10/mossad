import CoreGraphics
import CoreText
import Foundation

/// Every PDF of the app: the document laid out into pages first (the footer needs the page total), then drawn.
public enum PDFComposer {
    public static func data(_ document: ExportDocument, page: ExportPage = .standard()) -> Data {
        let fonts = PDFFonts()
        let layout = layout(document, page: page, fonts: fonts)
        return PDFDraw.data(layout, title: document.title, fonts: fonts)
    }

    public static func pageCount(_ data: Data) -> Int {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider) else { return 0 }
        return pdf.numberOfPages
    }

    static func layout(_ document: ExportDocument, page: ExportPage, fonts: PDFFonts = PDFFonts()) -> PDFLayout {
        let size = page.size
        let left = PDFStyle.marginX
        let width = size.width - PDFStyle.marginX * 2
        var blocks = PDFBlockLayout(fonts: fonts, left: left, width: width)
        blocks.header(document)
        for (index, block) in document.blocks.enumerated() {
            blocks.add(block, index: index)
            // One line of secondary text right over bars is their caption.
            if case .text(_, .secondary) = block, index + 1 < document.blocks.count, case .bars = document.blocks[index + 1] { blocks.holdNext() }
        }

        let paginator = PDFPaginator(slices: blocks.slices, headers: blocks.headers, top: PDFStyle.marginTop,
                                     bottom: size.height - PDFStyle.marginBottom, width: width)
        let pages = paginator.place(paginator.pages())
        let total = pages.count
        let laid = pages.enumerated().map { number, marks in
            PDFLayoutPage(marks: marks + footer(document.footer, page: number + 1, of: total, size: size, fonts: fonts))
        }
        return PDFLayout(size: size, pages: laid)
    }

    private static func footer(_ text: String, page: Int, of total: Int, size: CGSize, fonts: PDFFonts) -> [PDFMark] {
        let left = PDFStyle.marginX
        let width = size.width - PDFStyle.marginX * 2
        let ruleY = size.height - PDFStyle.footerRule
        let baseline = size.height - PDFStyle.footerBaseline
        let number = "\(page) / \(total)"
        let numberWidth = fonts.width(number, .footer)
        let shown = fonts.truncate(text, .footer, width: width - numberWidth - 24)
        let color = PDFRole.footer.spec.color
        var marks: [PDFMark] = [.rect(CGRect(x: left, y: ruleY, width: width, height: PDFStyle.rule), PDFStyle.hairline, radius: 0)]
        if !shown.isEmpty { marks.append(.text(shown, .footer, x: left, baseline: baseline, color: color, block: nil)) }
        marks.append(.text(number, .footer, x: left + width - numberWidth, baseline: baseline, color: color, block: nil))
        return marks
    }
}
