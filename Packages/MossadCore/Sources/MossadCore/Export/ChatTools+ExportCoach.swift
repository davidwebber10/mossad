import Foundation

/// Coach › Weekly review, Coach › Goals, and one chat as files: the same reads as `coach_profile`, `coach_goals`, and
/// `read_chat`, through the coach's show rule (`shownProfile`).
extension ChatTools {
    // MARK: Weekly review

    /// The reviews that are written and not sent yet (`WeeklyDigest.waiting`), as the page shows them.
    func exportWeekly() -> ExportResult? {
        guard let paths else { return nil }
        let waiting = WeeklyDigest.waiting(in: paths.coach)
        guard !waiting.isEmpty else { return nil }
        var blocks: [ExportBlock] = []
        for w in waiting {
            let d = w.digest
            blocks.append(.section((w.weekly ? "Week of " : "Month of ") + w.start.formatted(.dateTime.month(.abbreviated).day())))
            if let subject = d.subject.nonBlank { blocks.append(.text(subject, .lead)) }
            if let intro = d.intro.nonBlank { blocks.append(.text(intro, .body)) }
            // The page marks these with icons; the email's own words name them here.
            for (label, list) in [("What got better", d.improved), ("Try next", d.toWork)] {
                let items = list.compactMap(\.nonBlank)
                guard !items.isEmpty else { continue }
                blocks += [.subsection(label), .list(items.map { ExportItem($0) }, .bullet)]
            }
        }
        let document = ExportDocument(eyebrow: "Coach", title: "Weekly review", subtitle: ["Written, not sent yet"], blocks: blocks,
                                      footer: exportFooter("Weekly review"))
        return ExportResult(name: ExportFileName.clean("Weekly review \(Self.exportFileDay(now))"), content: .document(document))
    }

    // MARK: Goals

    func exportGoals() -> ExportResult? {
        guard paths != nil else { return nil }
        let goals = shownProfile.goalHistory
        guard goals.current != nil || !goals.offered.isEmpty || !goals.ended.isEmpty || !goals.finished.isEmpty else { return nil }
        func day(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }
        func hits(_ f: CoachFocus) -> String {
            "\(f.chances.filter { $0.outcome == .hit }.count) of \(f.chances.count) \(f.goal == nil ? "chances" : "1:1s at the target")"
        }
        var blocks: [ExportBlock] = []
        var tiles: [ExportTile] = []
        if let f = goals.current {
            let active = f.status == .active
            let progress = active ? GoalProgress(focus: f, facts: MeetingFactsCache().facts(for: records, owner: owner), now: now, people: filterPeople) : nil
            blocks += [.section(active ? "Your goal" : "Offered goal"), .text(f.plan, .lead)]
            if active {
                if !f.results.isEmpty { blocks.append(.text(hits(f), .secondary)) }
                if let since = f.accepted {
                    blocks.append(.text("Since \(since.formatted(.dateTime.month(.wide).day())). "
                                        + (f.goal == nil ? "Each review reports how the call went on it." : "The app measures each 1:1."), .note))
                }
            } else if let why = f.why.nonBlank {
                blocks.append(.text(why, .body))
            }
            if let goal = f.goal {
                if active { blocks.append(.text("Target: \(goal.targetText) of the talk in your 1:1s. Before the goal: \(goal.typicalText), \(goal.usualText).", .body)) }
                blocks.append(.text("The app measures each 1:1 from the transcript. A group meeting does not count."
                                    + (f.reviewDate.map { " Look at the goal again on \(day($0))." } ?? ""), .note))
            }
            if let progress {
                tiles.append(ExportTile(CommunicationTrends.short(.talkShare, progress.goal.target) + " or less", "target"))
                if let typical = progress.typicalSince { tiles.append(ExportTile(CommunicationTrends.short(.talkShare, typical), "typical 1:1 since")) }
                blocks += [.section("Progress"), .charts([Self.exportGoalChart(progress)])]
            }
            if active {
                blocks.append(.section("Call by call"))
                if let progress, let goal = f.goal {
                    if progress.since.isEmpty {
                        blocks.append(.text("No 1:1 since you took the goal. Each 1:1 shows here with its number.", .secondary))
                    } else {
                        blocks.append(.list(progress.since.reversed().map { p in
                            ExportItem("You talked \(CommunicationTrends.short(.talkShare, p.value)) in \u{201C}\(p.title)\u{201D}",
                                       detail: goal.meets(p.value) ? "At the target" : "Over the target", trailing: day(p.date))
                        }, .bullet))
                    }
                } else if f.results.isEmpty {
                    blocks.append(.text(f.goal == nil ? "No call had a chance for it yet. Each review says how the call went on it."
                                        : "No 1:1 since you took the goal. Each 1:1 shows here with its number.", .secondary))
                } else {
                    blocks.append(.list(f.results.reversed().map { r in
                        let outcome = f.goal != nil && r.outcome == .hit ? "At the target" : f.goal != nil && r.outcome == .missed ? "Over the target" : r.outcome.label
                        return ExportItem(r.evidence, detail: outcome, trailing: day(r.date))
                    }, .bullet))
                }
            }
        }
        for (label, foci, detail) in [("Learned", goals.finished, { (f: CoachFocus) in "Learned \(day(f.updated)), \(hits(f))" }),
                                      ("Ended", goals.ended, { (f: CoachFocus) in "Ended \(day(f.updated)), \(hits(f))" }),
                                      ("Not taken", goals.offered, { (f: CoachFocus) in "Offered \(day(f.proposed))" })] where !foci.isEmpty {
            blocks += [.section(label), .list(foci.map { ExportItem($0.plan, detail: detail($0)) }, .bullet)]
        }
        let document = ExportDocument(eyebrow: "Coach", title: "Goals", subtitle: goals.current?.status == .active ? ["One goal at a time"] : [],
                                      tiles: tiles, blocks: blocks, footer: exportFooter("Goals"))
        return ExportResult(name: ExportFileName.clean("Goals \(Self.exportFileDay(now))"), content: .document(document))
    }

    /// The chart of the Goals page, in percent: each 1:1 of the goal, the median before and since, and what was usual
    /// before as the band. The sentence is its caption.
    static func exportGoalChart(_ p: GoalProgress) -> ExportChart {
        ExportChart(title: p.goal.measure?.title ?? "Your talk share in 1:1s", caption: p.sentence + ".",
                    points: p.series.points.map { ExportPoint($0.date, $0.value * 100) },
                    line: p.series.line.map { ExportPoint($0.date, $0.value * 100) },
                    band: p.series.usual.map { $0.low * 100 ... $0.high * 100 }, unit: "%")
    }

    // MARK: Chat

    /// One chat, as `read_chat` finds it. A chat of a meeting that is not here (deleted, or left for another profile)
    /// gives nothing, and so does one of a call that records for another profile.
    func exportChat(_ id: String) -> ExportResult? {
        guard let uuid = UUID(uuidString: id), let chat = chats.first(where: { $0.id == uuid }), !chat.messages.isEmpty else { return nil }
        let meeting = chat.callID.flatMap { callID in records.first { $0.id == callID } }
        if let callID = chat.callID, meeting == nil, !(live?.id == callID && live?.moveTo == nil) { return nil }

        var blocks: [ExportBlock] = []
        for m in chat.messages {
            switch m.role {
            case .user:
                if let q = m.text.trimmingCharacters(in: .whitespacesAndNewlines).nonBlank { blocks.append(.subsection(q)) }
            case .assistant:
                blocks += Self.exportAnswerBlocks(m.text)
                if m.live == true { blocks.append(.text("Asked during the call. Names were not final.", .note)) }
                blocks += m.actionLines.map { .text($0, .secondary) }
            }
        }
        var subtitle = [chat.updated.formatted(.dateTime.month(.abbreviated).day().year())]
        if let meeting { subtitle.append("About \(meeting.title), \(meeting.start.formatted(.dateTime.month(.abbreviated).day().year()))") }
        let document = ExportDocument(eyebrow: "Chat", title: chat.title, subtitle: subtitle, blocks: blocks, footer: exportFooter(chat.title))
        return ExportResult(name: ExportFileName.clean("Chat - \(chat.title)"), content: .document(document))
    }

    /// An answer's Markdown as blocks, by the parse the Chat page draws (`ChatBlocks`). Links and marks become their
    /// words: a `mossad://` moment means nothing on paper.
    static func exportAnswerBlocks(_ text: String) -> [ExportBlock] {
        ChatBlocks.parse(text).compactMap { block -> ExportBlock? in
            switch block {
            case .heading(_, let text): return exportPlain(text).nonBlank.map { .text($0, .lead) }
            case .paragraph(let text): return exportPlain(text).nonBlank.map { .text($0, .body) }
            case .list(let ordered, let items):
                // The composer has one level of list: an item under another is a row of its own.
                let rows = items.compactMap { exportPlain($0.text).nonBlank }.map { ExportItem($0) }
                return rows.isEmpty ? nil : .list(rows, ordered ? .number : .bullet)
            case .quote(let q):
                return exportPlain(q.text).nonBlank.map { .quote(ExportQuote($0, by: q.speaker.map(exportPlain), at: q.time)) }
            case .code(_, let text):
                return text.nonBlank.map { .card(title: nil, blocks: [.text($0, .secondary)]) }
            case .table(let header, let rows):
                guard !header.isEmpty else { return nil }
                let cells = rows.map { row in
                    (0..<header.count).map { i in i < row.count ? exportTextCell(exportPlain(row[i])) : .empty }
                }
                return .table(ExportTable(columns: header.map { ExportColumn(exportPlain($0)) }, rows: cells))
            case .rule: return nil
            }
        }
    }

    private static let link = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#)
    private static let emphasis = try! NSRegularExpression(pattern: #"(?<![\w*])\*([^*\n]+)\*(?![\w*])"#)

    /// The words of a line of Markdown: a link's label, and no bold, italic, or code marks.
    static func exportPlain(_ text: String) -> String {
        var s = link.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
        s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        s = emphasis.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
        return s.trimmingCharacters(in: .whitespaces)
    }
}
