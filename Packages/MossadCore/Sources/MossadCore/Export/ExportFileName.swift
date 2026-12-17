import Foundation

public enum ExportFileName {
    static let limit = 120

    /// A name a file can have: `/ : \` and control characters become a space, runs of spaces become one, and at most
    /// 120 characters before the extension. Whole characters, so an emoji is never cut in two. Only the control
    /// category: `CharacterSet.controlCharacters` also holds the joiner inside emoji such as a family.
    public static func clean(_ name: String) -> String {
        let spaced = String(name.map { c -> Character in
            c == "/" || c == ":" || c == "\\" || c.unicodeScalars.contains { $0.properties.generalCategory == .control } ? " " : c
        })
        let words = spaced.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        let cut = String(words.prefix(limit)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? "Export" : cut
    }
}
