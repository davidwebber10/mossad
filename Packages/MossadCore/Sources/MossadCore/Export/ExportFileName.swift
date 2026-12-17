import Foundation

public enum ExportFileName {
    static let limit = 120
    /// Most file systems hold 255 bytes in a name; room is left for the extension and a number the save panel adds.
    static let byteLimit = 200

    /// A name a file can have: `/ : \` and control characters become a space, runs of spaces become one, and at most
    /// 120 characters and 200 UTF-8 bytes before the extension. Whole characters, so an emoji is never cut in two.
    /// Only the control category: `CharacterSet.controlCharacters` also holds the joiner inside emoji such as a family.
    public static func clean(_ name: String) -> String {
        let cut = fit(spaced(name), characters: limit, bytes: byteLimit)
        return cut.isEmpty ? "Export" : cut
    }

    /// "Weekly sync - Transcript": the title is cut, never the suffix that says what the file is.
    public static func make(_ stem: String, suffix: String? = nil) -> String {
        guard let suffix = suffix.map(spaced), !suffix.isEmpty else { return clean(stem) }
        let tail = " - " + suffix
        let head = fit(spaced(stem), characters: limit - tail.count, bytes: byteLimit - tail.utf8.count)
        return (head.isEmpty ? "Export" : head) + tail
    }

    private static func spaced(_ name: String) -> String {
        let spaced = String(name.map { c -> Character in
            c == "/" || c == ":" || c == "\\" || c.unicodeScalars.contains { $0.properties.generalCategory == .control } ? " " : c
        })
        return spaced.split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    private static func fit(_ text: String, characters: Int, bytes: Int) -> String {
        var out = ""
        var used = 0
        for c in text.prefix(max(characters, 0)) {
            let size = c.utf8.count
            guard used + size <= bytes else { break }
            out.append(c)
            used += size
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}
