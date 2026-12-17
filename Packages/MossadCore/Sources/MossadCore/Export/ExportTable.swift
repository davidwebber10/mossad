import Foundation

public struct ExportColumn: Equatable, Sendable {
    public var title: String
    public var trailing: Bool
    public var weight: Double

    public init(_ title: String, trailing: Bool = false, weight: Double = 1) {
        self.title = title
        self.trailing = trailing
        self.weight = weight
    }
}

/// A typed cell, so a CSV keeps numbers and dates that a sheet can sort. `empty` is a value that is not known.
public enum ExportCell: Equatable, Sendable {
    case text(String), number(Double, decimals: Int), date(Date), dateTime(Date), empty

    /// The cell as a PDF table shows it: "1,204", "Dec 12, 2026", "Dec 12, 2026, 2:05 PM".
    public func shown(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch self {
        case .text(let text): return text
        case .number(let value, let decimals):
            guard value.isFinite else { return "" }
            let places = max(decimals, 0)
            return value.formatted(.number.locale(locale).precision(.fractionLength(places)).grouping(.automatic))
        case .date(let date):
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
            style.timeZone = timeZone
            return date.formatted(style)
        case .dateTime(let date):
            var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
            style.timeZone = timeZone
            return date.formatted(style)
        case .empty: return ""
        }
    }
}

public struct ExportTable: Equatable, Sendable {
    public var columns: [ExportColumn]
    public var rows: [[ExportCell]]

    public init(columns: [ExportColumn], rows: [[ExportCell]]) {
        self.columns = columns
        self.rows = rows
    }
}

/// A CSV that Excel, Numbers, and Google Sheets open with no step: UTF-8 with a byte order mark, CRLF, typed cells.
public enum CSVWriter {
    public static func data(_ table: ExportTable, timeZone: TimeZone = .current) -> Data {
        var lines = [table.columns.map { field(.text($0.title), timeZone: timeZone) }.joined(separator: ",")]
        for row in table.rows {
            let padded = row + Array(repeating: .empty, count: max(table.columns.count - row.count, 0))
            lines.append(padded.map { field($0, timeZone: timeZone) }.joined(separator: ","))
        }
        return Data(("\u{FEFF}" + lines.map { $0 + "\r\n" }.joined()).utf8)
    }

    static func field(_ cell: ExportCell, timeZone: TimeZone) -> String {
        switch cell {
        case .text(let text):
            // A sheet runs a cell that starts with one of these as a formula: a title or a spoken line must stay text.
            // By the first scalar: a Character of "=" with a mark after it, or of CR LF, is neither "=" nor CR.
            let guarded = text.unicodeScalars.first.map { "=+-@\t\r".unicodeScalars.contains($0) } == true ? "'" + text : text
            guard guarded.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return guarded }
            return "\"" + guarded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        case .number(let value, let decimals):
            guard value.isFinite else { return "" }
            return String(format: "%.\(max(decimals, 0))f", value)
        case .date(let date): return stamp(date, "yyyy-MM-dd", timeZone)
        case .dateTime(let date): return stamp(date, "yyyy-MM-dd HH:mm", timeZone)
        case .empty: return ""
        }
    }

    private static func stamp(_ date: Date, _ format: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
