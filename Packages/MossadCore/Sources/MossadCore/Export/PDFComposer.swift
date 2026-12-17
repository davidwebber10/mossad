import CoreGraphics
import CoreText
import Foundation

/// A first plain form: each string of the document as a line of text, page after page.
public enum PDFComposer {
    public static func data(_ document: ExportDocument, page: ExportPage = .standard()) -> Data {
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: page.size)
        // The title is the only metadata: a PDF never names the app.
        let info = [kCGPDFContextTitle as String: document.title] as CFDictionary
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }

        let font = CTFontCreateUIFontForLanguage(.system, 10, nil) ?? CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        let text = document.allText.joined(separator: "\n")
        let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let setter = CTFramesetterCreateWithAttributedString(string)
        let frameRect = box.insetBy(dx: 56, dy: 56)
        var start = 0
        repeat {
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), CGPath(rect: frameRect, transform: nil), nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            if shown == 0 { break }
            start += shown
        } while start < string.length
        context.closePDF()
        return out as Data
    }

    public static func pageCount(_ data: Data) -> Int {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider) else { return 0 }
        return pdf.numberOfPages
    }
}
