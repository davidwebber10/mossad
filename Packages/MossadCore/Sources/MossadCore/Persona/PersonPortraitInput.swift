import Foundation

/// What a portrait's request holds of a person, from the read as the memory has it and the records as they are now.
extension PersonPortraitWriter {
    static let proofLines = 2
    static let proofCharacters = 300

    /// `brief`: the person's read, which shows. `talk`: the numbers of "You and <first name>", when the caller has
    /// them. Every saved person's name in a text is a handle, by the read's own helper (`PersonReadEvidence.Renames`).
    public static func input(person: String, name: String, brief: PersonBrief, context c: PersonReadEvidence.Context,
                             talk: PersonPageData.Talk? = nil) -> Input {
        let person = c.saved.isEmpty ? person : c.saved.canonical(person)
        let renames = PersonReadEvidence.Renames(name: name, context: c)
        var replacers: [String: PersonReadEvidence.Replacer] = [:]
        /// A moment as the record has it now: its pointer and the line's words with handles. None for a line that is
        /// no longer the person's, and for a meeting that is not here.
        func resolved(_ moments: [PersonaPointer]?) -> [(pointer: PersonaPointer, words: String)] {
            (moments ?? []).compactMap { m in
                guard let r = c.records[m.callID], let line = m.utterance(in: r, person: person, saved: c.saved) else { return nil }
                let keys = c.read[person]?[r.id] ?? Set(r.speakerNames.keys.filter { PersonaPointer.person(of: $0, in: r, saved: c.saved) == person })
                let replacer = replacers[r.id] ?? PersonReadEvidence.Replacer(renames.list(r, keys: keys))
                replacers[r.id] = replacer
                var words = replacer.apply(line.text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if words.count > proofCharacters { words = String(words.prefix(proofCharacters)) + "…" }
                return (PersonaPointer(callID: r.id, utterance: line), words)
            }
        }
        var points: [Point] = []
        func add(section: String, text: String, moments: [PersonaPointer]?) {
            let lines = resolved(moments)
            points.append(Point(id: "R\(points.count)", section: section, text: text, proofs: lines.prefix(proofLines).map(\.words), moments: lines.map(\.pointer)))
        }
        // R0 is the headline; a read with none starts at R1, so an id says the same thing in each request.
        if let headline = brief.headline.nonBlank {
            add(section: "headline", text: renames.plain(headline), moments: brief.headlineMoments)
        } else {
            points.append(Point(id: "R0", section: "headline", text: ""))
        }
        for section in brief.sections {
            for point in section.points {
                var text = renames.plain(point.text)
                if let say = point.say?.nonBlank { text += " Try: " + renames.plain(say) }
                add(section: renames.plain(section.title), text: text, moments: point.moments)
            }
        }
        return Input(name: name, points: points.filter { $0.text.nonBlank != nil }, talk: talkLine(talk), calls: brief.calls, readUpdated: brief.updated,
                     names: c.names.subtracting([name]))
    }

    /// "Talk numbers, counted by code: ...". Only the numbers that are known.
    static func talkLine(_ talk: PersonPageData.Talk?) -> String? {
        guard let talk else { return nil }
        var parts: [String] = []
        func number(_ v: Double) -> String { PersonPageData.Talk.number(v) }
        if let share = talk.share {
            let of = talk.shareOfOneOnOnes ? "of the talk in their 1:1s" : "of what the two said in their meetings together"
            parts.append("the Owner has \(PersonPageData.Talk.percent(share.you)) and P1 \(PersonPageData.Talk.percent(share.them)) \(of)")
        }
        if let q = talk.questions { parts.append("questions in each call: the Owner \(number(q.you)), P1 \(number(q.them))") }
        if let cuts = talk.cutIns { parts.append("cut-ins on the other in each hour: the Owner \(number(cuts.you)), P1 \(number(cuts.them))") }
        return parts.isEmpty ? nil : "Talk numbers, counted by code: " + parts.joined(separator: "; ") + "."
    }
}
