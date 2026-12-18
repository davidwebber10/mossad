import Foundation

/// The person page's own parts in words, for `read_person`: the archetype, the pulse, the read of now, the dials,
/// "You and them", and the phrases. All from `personPage`, so the tool has no rule of its own. Small talk is never
/// given to a tool: it is asked for with `smallTalk: false`, so its file is not even read.
extension ChatTools {
    /// The page for the tool, only where the coach's read of the person shows in this place. The pulse and the
    /// phrases follow the same switch here: another AI app gets them only with the reads.
    ///
    /// The count of the phrases reads every meeting, so it never starts while a call records (the gate of the
    /// app's own count, `PersonPhraseCount.start(recording:)`): the tool then gives the page without them.
    func toolPage(of id: String) -> PersonPageData? {
        guard let page = personPage(id, phrases: live != nil ? [] : nil, smallTalk: false), page.showsRead, !page.isOwner else { return nil }
        return page
    }

    /// "How Sam works", then the pulse: the parts over the read.
    func archetypeParts(_ page: PersonPageData) -> [String] {
        var parts: [String] = []
        if let a = page.archetype {
            let from = page.archetypeCalls.map { ", from \($0) \($0 == 1 ? "call" : "calls")" } ?? ""
            var lines = ["How \(page.first) works (the coach's archetype\(from)): \(a.name). \(a.line)"]
            if let s = a.superpower.nonBlank { lines.append("Superpower: \(s)") }
            if let k = a.kryptonite.nonBlank { lines.append("Kryptonite: \(k)") }
            if !page.archetypeChips.isEmpty { lines.append("Stands on: " + page.archetypeChips.map { chip in chip.callsText.map { "\(chip.words) (\($0))" } ?? chip.words }.joined(separator: ", ")) }
            parts.append(lines.joined(separator: "\n"))
        }
        if let pulse = page.pulse {
            let words = [pulse.stateWords].compactMap { $0 } + pulse.facts().map { "\($0.label): \($0.value)" }
            if !words.isEmpty { parts.append("Pulse: " + words.joined(separator: " | ")) }
        }
        return parts
    }

    /// The read of now with its sections, or what it waits for. A point says what to try and how many moments
    /// stand behind it; the words of a moment are on the page only.
    func readParts(_ page: PersonPageData) -> [String] {
        guard let brief = page.read else {
            return (page.readNeeds ?? page.readNeedsYes ?? page.readComing).map { ["The coach's read: not yet. \($0)"] } ?? []
        }
        var lines = ["The coach's read (from \(brief.calls) \(brief.calls == 1 ? "call" : "calls")):" + (brief.headline.nonBlank.map { " \($0)" } ?? "")]
        for section in brief.sections where !section.points.isEmpty {
            lines.append("\(section.title):")
            lines += section.points.map { point in
                var line = "- \(point.text)"
                if let say = point.say?.nonBlank { line += " Try: \(say)" }
                let detail = page.detail(of: point)
                let moments = detail?.proofs.count ?? 0
                let behind = [detail?.count, moments > 0 ? "\(moments) \(moments == 1 ? "moment" : "moments")" : nil].compactMap { $0 }
                return behind.isEmpty ? line : line + " (\(behind.joined(separator: ", ")))"
            }
        }
        return [lines.joined(separator: "\n")]
    }

    /// The dials with a dot, "You and <first>", and the phrases.
    func styleParts(_ page: PersonPageData) -> [String] {
        var parts: [String] = []
        let dials = page.knownDials.map { dial -> String in
            let left = dial.left.lowercased(), right = dial.right.lowercased()
            let setting = dial.help.map { " (\($0))" } ?? ""
            switch dial.leans {
            case .left: return "- Leans to: \(left), not \(right)\(setting)"
            case .right: return "- Leans to: \(right), not \(left)\(setting)"
            case nil: return "- Between \(left) and \(right)\(setting)"
            }
        }
        if !dials.isEmpty { parts.append("Style, from \(page.first)'s own moments:\n" + dials.joined(separator: "\n")) }
        if !page.pairs.isEmpty {
            parts.append("You and \(page.first):\n" + page.pairs.map { "- \($0.text) Tip: \($0.tip)" }.joined(separator: "\n"))
        }
        if !page.phrases.isEmpty {
            parts.append("Signature phrases (what \(page.first) says much more often than the other people in your meetings): "
                         + page.phrases.map { "\u{201C}\($0.text)\u{201D} \($0.count) times" }.joined(separator: ", "))
        } else if live != nil {
            // Not "none": the tool did not count.
            parts.append("Signature phrases: not counted while a call records.")
        }
        return parts
    }
}
