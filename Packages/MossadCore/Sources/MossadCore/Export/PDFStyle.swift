import CoreGraphics
import CoreText
import Foundation

public struct PDFColor: Equatable, Sendable {
    public var red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

    init(hex: UInt32, alpha: CGFloat = 1) {
        red = CGFloat((hex >> 16) & 0xFF) / 255
        green = CGFloat((hex >> 8) & 0xFF) / 255
        blue = CGFloat(hex & 0xFF) / 255
        self.alpha = alpha
    }

    func opacity(_ alpha: CGFloat) -> PDFColor {
        var color = self
        color.alpha = alpha
        return color
    }

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// Every number of the PDF's design, in one place.
enum PDFStyle {
    static let marginX: CGFloat = 56
    static let marginTop: CGFloat = 54
    static let marginBottom: CGFloat = 58
    /// From the page's foot: the footer's hairline and its text's baseline, inside the bottom margin.
    static let footerRule: CGFloat = 36
    static let footerBaseline: CGFloat = 22

    static let ink = PDFColor(hex: 0x1C1A17)
    static let secondary = PDFColor(hex: 0x6B665E)
    static let tertiary = PDFColor(hex: 0x746F66)
    static let hairline = ink.opacity(0.12)
    static let fill = ink.opacity(0.045)
    static let accent = PDFColor(hex: 0xA84D14)
    static let accentTint = PDFColor(hex: 0xC2601E, alpha: 0.08)
    static let paper = PDFColor(hex: 0xFFFFFF)
    static let done = PDFColor(hex: 0x1E8E5A)
    static let bar = secondary.opacity(0.5)
    static let dot = ink.opacity(0.3)

    static let rule: CGFloat = 0.5

    static let afterHeader: CGFloat = 22
    static let beforeSection: CGFloat = 22
    static let ruleToLabel: CGFloat = 12
    static let labelToContent: CGFloat = 9
    static let subsectionToContent: CGFloat = 6
    static let betweenParagraphs: CGFloat = 7
    static let betweenRows: CGFloat = 6
    static let betweenFigures: CGFloat = 8
    static let betweenBlocks: CGFloat = 14
    static let betweenSpeakers: CGFloat = 11

    static let monogram: CGFloat = 44
    static let monogramGap: CGFloat = 16
    static let eyebrowToTitle: CGFloat = 7
    static let titleToSubtitle: CGFloat = 3
    static let headerToTiles: CGFloat = 20

    static let tileRadius: CGFloat = 7
    static let tilePadding: CGFloat = 12
    static let tileLabelToValue: CGFloat = 7
    static let tileValueToNote: CGFloat = 2
    static let figureSize: CGFloat = 17
    static let figureSmallest: CGFloat = 12

    static let chipRadius: CGFloat = 9
    static let chipHeight: CGFloat = 18
    static let chipPadding: CGFloat = 8
    static let chipGap: CGFloat = 6

    static let cardRadius: CGFloat = 9
    static let cardPadding: CGFloat = 14

    static let markerColumn: CGFloat = 18
    static let checkBox: CGFloat = 9
    static let trailingGap: CGFloat = 12
    static let detailGap: CGFloat = 1

    static let factLabelShare: CGFloat = 0.32
    static let factLabelMax: CGFloat = 170
    static let columnGap: CGFloat = 14

    static let barLabelShare: CGFloat = 0.32
    static let barLabelMax: CGFloat = 170
    static let barTrack: CGFloat = 6
    static let barValueMin: CGFloat = 24
    static let barValueShare: CGFloat = 0.45
    static let barTrackMin: CGFloat = 90
    static let barLabelMin: CGFloat = 0.18

    static let chartGap: CGFloat = 22
    static let chartPlot: CGFloat = 92
    static let chartAxisToPlot: CGFloat = 6
    static let chartUnitGap: CGFloat = 6
    static let chartTitleToPlot: CGFloat = 10
    static let chartAxisGap: CGFloat = 5
    static let chartCaptionGap: CGFloat = 6
    static let chartLine: CGFloat = 1.5
    static let chartDot: CGFloat = 1.7

    static let quoteRule: CGFloat = 2
    static let quoteIndent: CGFloat = 14
    static let quoteToBy: CGFloat = 4

    static let tableCellX: CGFloat = 6
    static let tableHeaderBelow: CGFloat = 7
    /// A header in capitals has no leading above it: this keeps the block gap even to the eye.
    static let tableHeaderAbove: CGFloat = 4
    static let tableHeaderPitch: CGFloat = 10.5
    static let tableColumnShare: CGFloat = 0.5
    static let tableRowY: CGFloat = 6

    static let timeColumn: CGFloat = 44

    // A person's first page.
    static let heroMonogram: CGFloat = 52
    static let heroNameToSubtitle: CGFloat = 5
    static let heroToPanel: CGFloat = 24
    static let heroToFigures: CGFloat = 10
    static let panelRadius: CGFloat = 10
    static let panelPadding: CGFloat = 20
    static let panelLabelToName: CGFloat = 10
    static let panelNameToLine: CGFloat = 6
    static let panelLineMax: CGFloat = 400
    static let panelToRule: CGFloat = 16
    static let panelRuleToPowers: CGFloat = 14
    static let panelPowerLabelToText: CGFloat = 6
    static let panelColumnGap: CGFloat = 28
    /// Below this inner width the two sentences stand one under the other.
    static let panelSplitMin: CGFloat = 360
    static let panelRule = accent.opacity(0.22)
    /// The one accent rule of the first page: short, over the panel's label.
    static let panelKicker = CGSize(width: 22, height: 2)
    static let panelKickerToLabel: CGFloat = 9

    static let dialWordGap: CGFloat = 14
    static let dialWordShare: CGFloat = 0.24
    static let dialTrack: CGFloat = 2
    static let dialTick = CGSize(width: 1, height: 8)
    static let dialDot: CGFloat = 8
    static let dialRing: CGFloat = 11
    static let dialRingLine: CGFloat = 1.3
    static let betweenDials: CGFloat = 9
    static let dialsToLegend: CGFloat = 12
    static let legendMarkGap: CGFloat = 4
    static let legendItemGap: CGFloat = 12
    static let dialTrackColor = ink.opacity(0.1)
    static let dialTickColor = ink.opacity(0.28)
    static let dialRingColor = secondary

    static let phrasePaddingX: CGFloat = 10
    static let phrasePaddingY: CGFloat = 4.5
    static let phraseCountGap: CGFloat = 5
    static let phraseGap: CGFloat = 7

    static let weeksPlot: CGFloat = 48
    static let weeksBarGap: CGFloat = 4
    static let weeksBarMax: CGFloat = 24
    static let weeksBarRadius: CGFloat = 1.5
    static let weeksEmpty: CGFloat = 1.5
    static let weeksToneDot: CGFloat = 5
    static let weeksStateToPlot: CGFloat = 14
    static let weeksPlotToAxis: CGFloat = 5
    static let weeksAxisToFacts: CGFloat = 18
    static let weeksFactRuleToValue: CGFloat = 9
    static let weeksFactGap: CGFloat = 16
    static let weekBar = accent.opacity(0.85)
    static let weekEmpty = ink.opacity(0.18)

    static let pairMark: CGFloat = 15
    static let pairMarkGap: CGFloat = 10
    static let betweenPairs: CGFloat = 10

    static let splitBar: CGFloat = 8
    static let splitLabelToBar: CGFloat = 5
    static let splitBarToCaption: CGFloat = 6
    static let splitSeam: CGFloat = 1.5
    /// Opaque, since the two tones are drawn one over the other.
    static let splitOwner = PDFColor(hex: 0x8E8C8A)

    static let readHeadlineToSections: CGFloat = 16
    static let betweenReadSections: CGFloat = 22
    static let betweenReadPoints: CGFloat = 11
    static let readTextToTry: CGFloat = 3
    static let readTryGap: CGFloat = 4
    static let readTextToProofs: CGFloat = 5
    static let readProofIndent: CGFloat = 9
    static let readProofRule: CGFloat = 1
}

/// One kind of text: its size, weight, leading, tracking, case, color, and figures.
enum PDFRole: Sendable, Hashable {
    case eyebrow, title, subtitle, sectionLabel, subsection, lead, body, secondary, note
    /// A tile's value at the size its row can hold on one line.
    case figureValue(CGFloat)
    case figureLabel, tableHeader, tableCell, monogram, footer, time, speaker, tag, axis, trailing
    /// A person's name on the first page, the archetype under it, and a word that carries weight in a row.
    case display, archetype, bodyStrong
    /// A phrase chip's text by the phrase's weight, 1 the largest, its count, and the state of a rhythm in its capsule.
    case phrase(Int), phraseCount, state

    struct Spec {
        var size: CGFloat
        var semibold = false
        /// nil: a box from the cap height to the baseline, for a one line label in capitals.
        var leading: CGFloat?
        var tracking: CGFloat = 0
        var uppercase = false
        var color = PDFStyle.ink
        var tabular = false
    }

    var spec: Spec {
        switch self {
        case .eyebrow: Spec(size: 8.5, semibold: true, tracking: 0.8, uppercase: true, color: PDFStyle.accent)
        case .title: Spec(size: 24, semibold: true, leading: 29, tracking: -0.3)
        case .subtitle: Spec(size: 10.5, leading: 15, color: PDFStyle.secondary)
        case .sectionLabel: Spec(size: 8.5, semibold: true, tracking: 0.8, uppercase: true, color: PDFStyle.secondary)
        case .subsection: Spec(size: 10.5, semibold: true, leading: 15)
        case .lead: Spec(size: 12, leading: 17.5)
        case .body: Spec(size: 10, leading: 15)
        case .secondary: Spec(size: 9, leading: 13, color: PDFStyle.secondary)
        case .note: Spec(size: 8, leading: 11, color: PDFStyle.tertiary)
        case .figureValue(let size): Spec(size: size, semibold: true, leading: size * 21 / 17, tracking: -0.2, tabular: true)
        case .figureLabel: Spec(size: 8, semibold: true, tracking: 0.6, uppercase: true, color: PDFStyle.secondary)
        case .tableHeader: Spec(size: 8, semibold: true, tracking: 0.6, uppercase: true, color: PDFStyle.secondary)
        case .tableCell: Spec(size: 9.5, leading: 13, tabular: true)
        case .monogram: Spec(size: 16, semibold: true, leading: 20, color: PDFStyle.accent)
        case .footer: Spec(size: 8, leading: 11, color: PDFStyle.tertiary, tabular: true)
        case .time: Spec(size: 8.5, leading: 15, color: PDFStyle.tertiary, tabular: true)
        case .speaker: Spec(size: 10, semibold: true, leading: 15)
        case .tag: Spec(size: 9, leading: 13)
        case .axis: Spec(size: 8, leading: 11, color: PDFStyle.tertiary, tabular: true)
        case .trailing: Spec(size: 9, leading: 15, color: PDFStyle.secondary, tabular: true)
        case .display: Spec(size: 28, semibold: true, leading: 33, tracking: -0.5)
        case .archetype: Spec(size: 20, semibold: true, leading: 25, tracking: -0.3)
        case .bodyStrong: Spec(size: 10, semibold: true, leading: 15)
        case .phrase(let weight): Spec(size: Self.phraseSize(weight), semibold: true, leading: Self.phraseSize(weight) * 1.35)
        case .phraseCount: Spec(size: 8, leading: 11, color: PDFStyle.secondary, tabular: true)
        case .state: Spec(size: 9, semibold: true, leading: 13)
        }
    }

    /// The reading, subtitle, and secondary sizes of the scale, so a chip adds no size of its own.
    private static func phraseSize(_ weight: Int) -> CGFloat {
        switch weight {
        case ...1: 12
        case 2: 10.5
        default: 9
        }
    }
}

/// The fonts of one composition, made once and measured through Core Text. Not shared across threads.
final class PDFFonts {
    struct Metrics { var ascent: CGFloat, descent: CGFloat, capHeight: CGFloat }

    private var fonts: [PDFRole: CTFont] = [:]
    private var metrics: [PDFRole: Metrics] = [:]

    func font(_ role: PDFRole) -> CTFont {
        if let font = fonts[role] { return font }
        let spec = role.spec
        let base = CTFontCreateUIFontForLanguage(.system, spec.size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, spec.size, nil)
        var attributes: [CFString: Any] = [:]
        if spec.semibold { attributes[kCTFontTraitsAttribute] = [kCTFontWeightTrait: 0.3] as CFDictionary }
        if spec.tabular {
            attributes[kCTFontFeatureSettingsAttribute] = [[
                kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector,
            ]] as CFArray
        }
        var font = base
        if !attributes.isEmpty {
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attributes as CFDictionary)
            font = CTFontCreateWithFontDescriptor(descriptor, spec.size, nil)
        }
        fonts[role] = font
        return font
    }

    func metrics(_ role: PDFRole) -> Metrics {
        if let known = metrics[role] { return known }
        let font = font(role)
        let value = Metrics(ascent: CTFontGetAscent(font), descent: CTFontGetDescent(font), capHeight: CTFontGetCapHeight(font))
        metrics[role] = value
        return value
    }

    /// The height of one line of the role: its leading, or its cap height for a label in capitals.
    func lineHeight(_ role: PDFRole) -> CGFloat {
        role.spec.leading ?? metrics(role).capHeight
    }

    /// Where the baseline sits below the top of a line's box.
    func baseline(_ role: PDFRole) -> CGFloat {
        let m = metrics(role)
        guard let leading = role.spec.leading else { return m.capHeight }
        return (leading - (m.ascent + m.descent)) / 2 + m.ascent
    }

    func shown(_ text: String, _ role: PDFRole) -> String {
        role.spec.uppercase ? text.uppercased() : text
    }

    func attributed(_ text: String, _ role: PDFRole, color: PDFColor? = nil) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(role),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): (color ?? role.spec.color).cgColor,
        ]
        if role.spec.tracking != 0 { attributes[NSAttributedString.Key(kCTKernAttributeName as String)] = role.spec.tracking }
        return NSAttributedString(string: text, attributes: attributes)
    }

    func width(_ text: String, _ role: PDFRole) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let line = CTLineCreateWithAttributedString(attributed(text, role))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
    }

    /// The text broken into lines that fit the width; a word longer than the width breaks between characters.
    func wrap(_ text: String, _ role: PDFRole, width: CGFloat) -> [String] {
        let shown = shown(text, role)
        var out: [String] = []
        for paragraph in shown.components(separatedBy: .newlines) {
            guard !paragraph.isEmpty else { out.append(""); continue }
            let string = attributed(paragraph, role)
            let ns = string.string as NSString
            let setter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            let room = Double(max(width, 1))
            while start < ns.length {
                var count = CTTypesetterSuggestLineBreak(setter, start, room)
                if count <= 0 { count = max(CTTypesetterSuggestClusterBreak(setter, start, room), 1) }
                let piece = ns.substring(with: NSRange(location: start, length: count))
                out.append(piece.trimmingCharacters(in: .whitespaces))
                start += count
            }
        }
        return out.isEmpty ? [""] : out
    }

    /// One line, cut with an ellipsis when it does not fit.
    func truncate(_ text: String, _ role: PDFRole, width: CGFloat) -> String {
        let shown = shown(text, role)
        guard self.width(shown, role) > width else { return shown }
        let characters = Array(shown)
        var low = 0, high = characters.count
        while low < high {
            let mid = (low + high + 1) / 2
            if self.width(String(characters[..<mid]) + "…", role) <= width { low = mid } else { high = mid - 1 }
        }
        return String(characters[..<low]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
