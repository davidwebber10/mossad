import Foundation

/// The person page's own parts as the profile PDF's blocks. Every word and number comes from `personPage`: the PDF
/// has no rule of its own for them.
extension ChatTools {
    /// The most moments under one point of the read, and the most characters of one of them.
    static let proofLines = 3
    static let proofCharacters = 120

    /// `id`: the saved person of the page, when there is one. A voice with no saved person has the Pulse alone,
    /// which is a count of the meetings under that name.
    func personExportExtras(id: String?, name: String, isOwner: Bool, calendar: Calendar = .current) -> PersonExportExtras {
        if let page = id.flatMap({ personPage($0, calendar: calendar) }) { return personExportExtras(page, calendar: calendar) }
        guard id == nil, !isOwner else { return PersonExportExtras() }
        let meetings = PersonMeetings(records: records, name: name, people: filterPeople, now: now)
        guard PersonPulse.starts(meetings).contains(where: { $0 <= now }) else { return PersonExportExtras() }
        return PersonExportExtras(weeks: Self.exportWeeks(PersonPulse.make(meetings, now: now, calendar: calendar), calendar: calendar))
    }

    func personExportExtras(_ page: PersonPageData, calendar: Calendar = .current) -> PersonExportExtras {
        var extras = PersonExportExtras()
        if let a = page.archetype {
            extras.archetype = a.name
            extras.line = a.line
            extras.superpower = a.superpower
            extras.kryptonite = a.kryptonite
        }
        extras.weeks = page.pulse.map { Self.exportWeeks($0, calendar: calendar) }
        // The owner's own read is no part of the owner's profile.
        if !page.isOwner, let read = page.read {
            func point(_ p: PersonBrief.Point) -> ExportRead.Point {
                ExportRead.Point(p.text, say: p.say, proofs: (page.detail(of: p)?.proofs ?? []).prefix(Self.proofLines).map(exportProof))
            }
            extras.read = ExportRead(headline: read.headline, sections: read.sections.map { ExportRead.Section($0.title, points: $0.points.map(point)) })
        }
        extras.dials = page.dials.map { d in
            ExportDial(left: d.left, right: d.right, value: d.person, owner: d.owner, leans: d.leans.map { $0 == .left ? .left : .right } ?? .none)
        }
        extras.pairs = page.pairs.map { ExportPair(differs: $0.kind == .differs, text: $0.text, tip: $0.tip) }
        if let talk = page.talk {
            if let share = talk.share, let caption = talk.caption {
                extras.talk = ExportSplit(left: share.you, right: share.them, leftLabel: "You \(PersonPageData.Talk.percent(share.you))",
                                          rightLabel: "\(page.first) \(PersonPageData.Talk.percent(share.them))",
                                          caption: caption.prefix(1).uppercased() + caption.dropFirst())
            }
            func tile(_ two: PersonPageData.Two?, _ label: String) -> ExportTile? {
                two.map { ExportTile("\(PersonPageData.Talk.number($0.you)) · \(PersonPageData.Talk.number($0.them))", label, note: "you · \(page.first)") }
            }
            extras.cutIns = tile(talk.cutIns, "cut-ins an hour")
            extras.questions = tile(talk.questions, "questions a call")
        }
        extras.smallTalk = page.smallTalk.map { ExportItem($0.text, trailing: exportDay($0.date)) }
        extras.phrases = page.phrases.enumerated().map { ExportPhrase($0.element.text, count: $0.element.count, weight: SignaturePhrases.weight(rank: $0.offset)) }
        return extras
    }

    /// "Dec 3 · “what does that compare with?”": the day, then the person's own words, cut at a word when they are long.
    func exportProof(_ proof: PersonPageData.Proof) -> String {
        var words = proof.words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if words.count > Self.proofCharacters {
            let cut = words.prefix(Self.proofCharacters)
            words = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "\u{2026}"
        }
        return "\(exportDay(proof.day)) · \u{201C}\(words)\u{201D}"
    }

    /// "Dec 3", and with the year once the day is a year or more back: "Dec 3, 2025".
    func exportDay(_ day: Date) -> String {
        now.timeIntervalSince(day) < 330 * 86_400 ? day.formatted(.dateTime.month(.abbreviated).day()) : shortDay(day)
    }

    static func exportWeeks(_ pulse: PersonPulse, calendar: Calendar = .current) -> ExportWeeks {
        let tone: ExportWeeks.Tone
        switch pulse.state {
        case .inRhythm: tone = .good
        case .quiet: tone = .attention
        case .none: tone = .plain
        }
        return ExportWeeks(counts: pulse.weeks, labels: pulse.monthLabels(calendar: calendar).map { ExportWeeks.Label(index: $0.index, text: $0.text) },
                           state: pulse.stateWords, stateTone: tone, facts: pulse.facts(calendar: calendar).map { ExportFact($0.label, $0.value) })
    }
}
