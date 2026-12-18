import Foundation

/// A page as a file: a header and blocks, pure values that `PDFComposer` lays out and draws.
public struct ExportDocument: Equatable, Sendable {
    public var eyebrow: String
    public var title: String
    public var subtitle: [String]
    public var monogram: String?
    public var tiles: [ExportTile]
    public var blocks: [ExportBlock]
    public var footer: String

    public init(eyebrow: String, title: String, subtitle: [String] = [], monogram: String? = nil,
                tiles: [ExportTile] = [], blocks: [ExportBlock], footer: String) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.monogram = monogram
        self.tiles = Array(tiles.prefix(4))
        self.blocks = blocks
        self.footer = footer
    }

    /// A hero as the first block is the header: the title, the subtitle, the monogram, and the tiles are not drawn.
    var leadsWithHero: Bool {
        if case .hero(let hero)? = blocks.first { return !hero.name.isEmpty }
        return false
    }

    /// Every string of the document in reading order, for tests and for the composer's own checks.
    public var allText: [String] {
        var out: [String] = []
        if leadsWithHero {
            out.append(eyebrow)
        } else {
            if let monogram { out.append(monogram) }
            out += [eyebrow, title] + subtitle
            out += tiles.flatMap(\.allText)
        }
        out += blocks.flatMap(\.allText)
        out.append(footer)
        return out.filter { !$0.isEmpty }
    }
}

public struct ExportTile: Equatable, Sendable {
    public var value: String
    public var label: String
    public var note: String?

    public init(_ value: String, _ label: String, note: String? = nil) {
        self.value = value
        self.label = label
        self.note = note
    }

    var allText: [String] { [value, label] + (note.map { [$0] } ?? []) }
}

public enum ExportTextStyle: Sendable { case lead, body, secondary, note }
public enum ExportMarker: Sendable { case bullet, number, check }

public struct ExportItem: Equatable, Sendable {
    public var text: String
    public var detail: String?
    public var trailing: String?
    public var done: Bool

    public init(_ text: String, detail: String? = nil, trailing: String? = nil, done: Bool = false) {
        self.text = text
        self.detail = detail
        self.trailing = trailing
        self.done = done
    }
}

public struct ExportFact: Equatable, Sendable {
    public var label: String
    public var value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

public struct ExportBar: Equatable, Sendable {
    public var label: String
    public var value: String
    public var fraction: Double
    public var strong: Bool

    public init(_ label: String, value: String, fraction: Double, strong: Bool = false) {
        self.label = label
        self.value = value
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        self.strong = strong
    }
}

public struct ExportPoint: Equatable, Sendable {
    public var date: Date
    public var value: Double

    public init(_ date: Date, _ value: Double) {
        self.date = date
        self.value = value
    }
}

public struct ExportChart: Equatable, Sendable {
    public var title: String
    public var caption: String?
    /// One dot for each meeting.
    public var points: [ExportPoint]
    /// The line, a median per step.
    public var line: [ExportPoint]
    /// The usual band.
    public var band: ClosedRange<Double>?
    public var unit: String?

    public init(title: String, caption: String? = nil, points: [ExportPoint], line: [ExportPoint] = [],
                band: ClosedRange<Double>? = nil, unit: String? = nil) {
        self.title = title
        self.caption = caption
        self.points = points
        self.line = line
        self.band = band
        self.unit = unit
    }
}

public struct ExportQuote: Equatable, Sendable {
    public var text: String
    public var by: String?
    public var at: String?

    public init(_ text: String, by: String? = nil, at: String? = nil) {
        self.text = text
        self.by = by
        self.at = at
    }
}

public struct ExportLine: Equatable, Sendable {
    public var time: String
    public var speaker: String
    public var text: String
    public var isOwner: Bool

    public init(time: String, speaker: String, text: String, isOwner: Bool = false) {
        self.time = time
        self.speaker = speaker
        self.text = text
        self.isOwner = isOwner
    }
}

public enum ExportBlock: Equatable, Sendable {
    case section(String), subsection(String)
    case text(String, ExportTextStyle)
    case list([ExportItem], ExportMarker)
    case facts([ExportFact])
    case tiles([ExportTile])
    case tags([String])
    case bars([ExportBar])
    /// Two in a row.
    case charts([ExportChart])
    case table(ExportTable)
    case card(title: String?, blocks: [ExportBlock])
    case quote(ExportQuote)
    case transcript([ExportLine])
    case pageBreak
    /// A person's first-page head; see `ExportHero`.
    case hero(ExportHero)
    /// One row for each dial; `name` is the person's first name, for the legend under them.
    case dials([ExportDial], name: String)
    /// Chips that wrap, each phrase in quotes with its count.
    case phrases([ExportPhrase])
    case weeks(ExportWeeks)
    /// Rows with a mark for "differs" or "matches", each with its tip under it.
    case pairs([ExportPair])
    case split(ExportSplit)
    case read(ExportRead)

    var allText: [String] {
        switch self {
        case .section(let text), .subsection(let text), .text(let text, _): [text]
        case .list(let items, _): items.flatMap { [$0.text, $0.detail, $0.trailing].compactMap { $0 } }
        case .facts(let facts): facts.flatMap { [$0.label, $0.value] }
        case .tiles(let tiles): tiles.flatMap(\.allText)
        case .tags(let tags): tags
        case .bars(let bars): bars.flatMap { [$0.label, $0.value] }
        case .charts(let charts): charts.flatMap { [$0.title] + ($0.caption.map { [$0] } ?? []) }
        case .table(let table): table.columns.map(\.title) + table.rows.flatMap { $0.map { $0.shown() } }
        case .card(let title, let blocks): (title.map { [$0] } ?? []) + blocks.flatMap(\.allText)
        case .quote(let quote): [quote.text, quote.by, quote.at].compactMap { $0 }
        case .transcript(let lines):
            // The speaker's name is drawn only where the speaker changes.
            lines.indices.flatMap { i -> [String] in
                let line = lines[i]
                let named = i == 0 || lines[i - 1].speaker != line.speaker
                return named ? [line.time, line.speaker, line.text] : [line.time, line.text]
            }
        case .pageBreak: []
        case .hero(let hero): hero.allText
        case .dials(let dials, let name): dials.flatMap { [$0.left, $0.right] } + ExportDial.legend(dials, name: name)
        case .phrases(let phrases): phrases.filter { !$0.text.isEmpty }.flatMap { [$0.quoted, $0.countText] }
        case .weeks(let weeks): weeks.allText
        case .pairs(let pairs): pairs.filter { !$0.text.isEmpty }.flatMap { [$0.text] + ($0.tip.map { [$0] } ?? []) }
        case .split(let split): split.allText
        case .read(let read): read.allText
        }
    }
}
