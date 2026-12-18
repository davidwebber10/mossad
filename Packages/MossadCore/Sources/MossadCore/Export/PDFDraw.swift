import CoreGraphics
import CoreText
import Foundation

/// Draws laid out pages into a PDF. Text is drawn as text, so it can be selected and searched.
enum PDFDraw {
    static func data(_ layout: PDFLayout, title: String, fonts: PDFFonts) -> Data {
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: layout.size)
        // The title is the only metadata: a PDF never names the app.
        let info = [kCGPDFContextTitle as String: title] as CFDictionary
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }
        for page in layout.pages {
            context.beginPDFPage(nil)
            for mark in page.marks { draw(mark, in: context, height: layout.size.height, fonts: fonts) }
            context.endPDFPage()
        }
        context.closePDF()
        return out as Data
    }

    /// Marks are in points from the top; a PDF page counts from the bottom.
    private static func flip(_ rect: CGRect, _ height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func draw(_ mark: PDFMark, in context: CGContext, height: CGFloat, fonts: PDFFonts) {
        switch mark {
        case .text(let text, let role, let x, let baseline, let color, _):
            let line = CTLineCreateWithAttributedString(fonts.attributed(text, role, color: color))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: height - baseline)
            CTLineDraw(line, context)
        case .rect(let rect, let color, let radius):
            context.setFillColor(color.cgColor)
            let flipped = flip(rect, height)
            let r = min(radius, flipped.width / 2, flipped.height / 2)
            context.addPath(CGPath(roundedRect: flipped, cornerWidth: r, cornerHeight: r, transform: nil))
            context.fillPath()
        case .circle(let rect, let color):
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: flip(rect, height))
        case .box(let rect, let color, let width):
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            let flipped = flip(rect, height).insetBy(dx: width / 2, dy: width / 2)
            context.addPath(CGPath(roundedRect: flipped, cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.strokePath()
        case .path(let points, let color, let width):
            guard let first = points.first else { return }
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: first.x, y: height - first.y))
            for point in points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: height - point.y)) }
            context.strokePath()
        case .ring(let rect, let color, let width):
            let flipped = flip(rect, height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: flipped)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.strokeEllipse(in: flipped.insetBy(dx: width / 2, dy: width / 2))
        case .check(let rect, let color):
            let flipped = flip(rect, height)
            context.setFillColor(color.cgColor)
            context.addPath(CGPath(roundedRect: flipped, cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.fillPath()
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setLineWidth(1.2)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            let w = flipped.width, h = flipped.height
            context.move(to: CGPoint(x: flipped.minX + w * 0.24, y: flipped.minY + h * 0.52))
            context.addLine(to: CGPoint(x: flipped.minX + w * 0.43, y: flipped.minY + h * 0.3))
            context.addLine(to: CGPoint(x: flipped.minX + w * 0.77, y: flipped.minY + h * 0.72))
            context.strokePath()
        }
    }
}
