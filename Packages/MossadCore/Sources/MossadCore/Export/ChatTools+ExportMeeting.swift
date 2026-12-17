import Foundation

/// A meeting as files: its page as a PDF (with or without the transcript), its Analytics tab, its transcript and
/// action items as CSV, the Meetings list, and the page "Before this meeting". The same reads as `read_meeting`,
/// `meeting_analytics`, and `prep`, made into blocks and cells. Nothing of the coach: no review, no rating.
extension ChatTools {
    func exportMeeting(_ id: String, transcript: Bool) -> ExportResult? {
        guard let r = written(id) else { return nil }
        let long = r.isLongCall
        var blocks: [ExportBlock] = []

        if let summary = r.summary?.nonBlank {
            var overview = summaryBlocks(summary)
            if let headline = r.headline?.nonBlank {
                overview.insert(.text(plain(headline), .lead), at: 0)
            } else if case .text(let first, .body)? = overview.first {
                overview[0] = .text(first, .lead)
            }
            blocks += [.section("Summary")] + overview
        }
        if !r.topics.isEmpty {
            blocks.append(.section("Topics"))
            for t in r.topics { blocks += [.subsection(plain(t.title))] + summaryBlocks(t.summary, headings: false) }
        }
        let items = actionItemRows(r)
        if !items.isEmpty {
            blocks += [.section("Action items"), .list(items.map { i in
                ExportItem(i.task, detail: i.owner, trailing: i.state, done: i.state == Self.doneWord)
            }, .check)]
        }
        if !r.decisions.isEmpty {
            blocks += [.section("Decisions"), .list(r.decisions.map { ExportItem($0.text, trailing: $0.at.map { clockText($0, long: long) }) }, .bullet)]
        }
        blocks += pointBlocks(r, long: long)
        if let marks = BookmarkIndex.groups([r]).first?.bookmarks, !marks.isEmpty {
            blocks += [.section("Bookmarks"), .list(marks.map { b in
                ExportItem(b.note?.nonBlank ?? "Bookmark", detail: b.said.map { "\($0.speaker): \($0.text)" }, trailing: clockText(b.offset, long: long))
            }, .bullet)]
        }
        if r.isNotesOnly, r.utterances.isEmpty, let notes = r.gemini?.notes?.nonBlank {
            blocks += [.section("Notes by Gemini")] + summaryBlocks(notes)
        }
        // Gemini's notes give words, not times: no share by time.
        let talkers = lanes(r).filter { $0.seconds > 0 }
        let total = talkers.reduce(0) { $0 + $1.seconds }
        if !r.isNotesOnly, total > 0 {
            blocks += [.section("Talk share"), .bars(talkers.map { lane in
                let share = lane.seconds / total
                return ExportBar(lane.name, value: "\(MeetingFindings.span(lane.seconds)) · \(Self.percent(share))", fraction: share,
                                 strong: isOwnerVoice(lane.key, in: r))
            })]
        }
        let invited = invitedRows(r)
        if !invited.isEmpty {
            blocks += [.section("Invited"), .list(invited.map { ExportItem($0.name, detail: $0.email) }, .bullet)]
        }
        if transcript {
            let lines = transcriptLines(r)
            if !lines.isEmpty { blocks += [.pageBreak, .section("Transcript"), .transcript(lines)] }
        }

        var tiles = [ExportTile(AnalyticsFindings.duration(r.end.timeIntervalSince(r.start)), "Length")]
        let voices = Set(r.utterances.map { MarkdownWriter.displayNames(r)[$0.speakerKey] ?? $0.speakerKey })
        if !voices.isEmpty {
            tiles.append(ExportTile("\(voices.count)", "People", note: r.attendees.isEmpty ? nil : "\(r.attendees.count) invited"))
        }
        // Without a summary the counts are not known: no tile, never a 0.
        if r.summary != nil {
            tiles.append(ExportTile("\(r.actionItems.count)", "Action items"))
            tiles.append(ExportTile("\(r.decisions.count)", "Decisions"))
        }
        let document = ExportDocument(eyebrow: "Meeting", title: r.title, subtitle: subtitle(r), tiles: tiles, blocks: blocks, footer: exportFooter(r.title))
        return ExportResult(name: fileName(r), content: .document(document))
    }

    func exportMeetingAnalytics(_ id: String) -> ExportResult? {
        guard let r = written(id) else { return nil }
        let commitments = paths.flatMap { CommitmentBook.peek(in: $0.commitments) }?.items ?? []
        // No review and no rating: the coach is not in a meeting's export.
        let a = MeetingAnalytics(record: r, owner: owner, history: MeetingFactsCache().facts(for: records, owner: owner),
                                 people: fullDirectory, commitments: commitments)
        guard !a.isEmpty else { return nil }
        let doc = AnalyticsExport(a: a, record: r, long: r.isLongCall)
        let document = ExportDocument(eyebrow: "Meeting analytics", title: r.title, subtitle: subtitle(r), tiles: doc.tiles, blocks: doc.blocks,
                                      footer: exportFooter(r.title))
        return ExportResult(name: fileName(r, " - Analytics"), content: .document(document))
    }

    func exportTranscript(_ id: String) -> ExportResult? {
        guard let r = written(id), !r.utterances.isEmpty else { return nil }
        let names = MarkdownWriter.displayNames(r)
        let rows = Transcript.interleaved(r.utterances).map { u -> [ExportCell] in
            [.text(MarkdownWriter.timestamp(u.start)), .number(Double(Int(max(0, u.start))), decimals: 0),
             .text(names[u.speakerKey] ?? u.speakerKey), .text(u.text)]
        }
        let table = ExportTable(columns: [ExportColumn("Time", weight: 0.6), ExportColumn("Seconds", trailing: true, weight: 0.6),
                                          ExportColumn("Speaker"), ExportColumn("Text", weight: 4)], rows: rows)
        return ExportResult(name: fileName(r, " - Transcript"), content: .table(table))
    }

    func exportActionItems(_ id: String) -> ExportResult? {
        guard let r = written(id) else { return nil }
        let items = actionItemRows(r)
        guard !items.isEmpty else { return nil }
        let rows = items.map { i -> [ExportCell] in
            [i.owner.map(ExportCell.text) ?? .empty, .text(i.task), i.state.map(ExportCell.text) ?? .empty]
        }
        let table = ExportTable(columns: [ExportColumn("Owner"), ExportColumn("Item", weight: 3), ExportColumn("State", weight: 0.6)], rows: rows)
        return ExportResult(name: fileName(r, " - Action items"), content: .table(table))
    }

    func exportMeetingList(_ ids: [String]?) -> ExportResult? {
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let list = ids.map { $0.compactMap { byID[$0] } } ?? records
        guard !list.isEmpty else { return nil }
        func text(_ s: String?) -> ExportCell { s?.nonBlank.map(ExportCell.text) ?? .empty }
        let rows = list.map { r -> [ExportCell] in
            let people = Set(r.speakerNames.values.filter { !$0.hasPrefix("Speaker ") } + r.attendees.filter { !$0.contains("@") }).sorted()
            // The counts come from the summary: with none they are not known.
            let known = r.summary != nil
            return [.date(r.start), .dateTime(r.start), .dateTime(r.end), .number((r.end.timeIntervalSince(r.start) / 60).rounded(), decimals: 0),
                    .text(r.title), .text(r.platform.displayName), text(r.kind), text(r.tags.joined(separator: "; ")), text(people.joined(separator: "; ")),
                    known ? .number(Double(r.actionItems.count), decimals: 0) : .empty, known ? .number(Double(r.decisions.count), decimals: 0) : .empty,
                    .text(r.sourceLabel ?? "Recording")]
        }
        let columns = [ExportColumn("Date"), ExportColumn("Start"), ExportColumn("End"), ExportColumn("Minutes", trailing: true, weight: 0.6),
                       ExportColumn("Title", weight: 2.5), ExportColumn("Platform"), ExportColumn("Kind"), ExportColumn("Tags"), ExportColumn("People", weight: 2),
                       ExportColumn("Action items", trailing: true, weight: 0.6), ExportColumn("Decisions", trailing: true, weight: 0.6), ExportColumn("Source")]
        return ExportResult(name: ExportFileName.clean("Meetings \(stamp(now))"), content: .table(ExportTable(columns: columns, rows: rows)))
    }

    func exportPrep(_ upcomingID: String) -> ExportResult? {
        let (all, upcoming, snapshot) = catalog(now: now)
        guard snapshot != nil, let meeting = upcoming.first(where: { $0.id == upcomingID }) else { return nil }
        let directory = fullDirectory
        let commitments = paths.flatMap { CommitmentBook.peek(in: $0.commitments) }?.items
        let prep = MeetingPrep(meeting: meeting, owner: owner, records: records, facts: MeetingFactsCache().facts(for: records, owner: owner),
                               commitments: commitments, people: directory, ownerEmails: [settings.ownerEmail], now: now)
        var blocks: [ExportBlock] = []

        if let book {
            let oneOnOne = OneOnOne.person(ofInvite: meeting.attendees, owner: owner, directory: directory, ownerEmails: [settings.ownerEmail], people: saved)
            let points = book.points(for: SeriesCatalog.series(of: meeting, in: all), meeting: meeting, oneOnOne: oneOnOne, canonical: saved.canonical).filter(\.isOpen)
            // A person's points belong to a 1:1 with them: here only how many wait, as the page says it.
            let waiting = book.personCounts(NextTimeInvite.personIDs(meeting.attendees, people: saved), oneOnOne: oneOnOne, canonical: saved.canonical)
            var part: [ExportBlock] = []
            if !points.isEmpty { part.append(.list(points.map { ExportItem($0.text) }, .check)) }
            for w in waiting {
                let name = SeriesNamesCore.first(saved.name(of: w.person) ?? w.person)
                part.append(.text("\(w.count) \(w.count == 1 ? "point" : "points") for \(name), for your next 1:1", .secondary))
            }
            if !part.isEmpty { blocks += [.section("Your points")] + part }
        }

        let nothing = prep.lastTime == nil && prep.promises.isEmpty && prep.series == nil && prep.tasksKnown
        if let line = prep.inOneLine {
            blocks += [.section("Before this meeting"), .text(line, .lead)]
        } else if nothing {
            blocks += [.section("Before this meeting"), .text(prep.people.isEmpty ? "No earlier meeting with this title, and the invited people are not known yet."
                                                             : "No earlier meeting of this series or with these people.", .body)]
        }

        if !prep.invited.isEmpty {
            blocks += [.section("Invited"), .list(prep.invited.map { i in
                guard let name = i.person else { return ExportItem(i.name, detail: "Not in People yet") }
                guard let p = prep.people.first(where: { $0.name == name }), let last = p.lastMet else {
                    return ExportItem(i.name, detail: "No recorded meeting together yet")
                }
                var facts = ["Last recorded together \(shortDay(last.start))",
                             p.recent == 0 ? "not in the last 90 days" : "\(p.recent) \(p.recent == 1 ? "time" : "times") in 90 days"]
                if let fact = p.fact { facts.append(fact.text) }
                return ExportItem(i.name, detail: facts.joined(separator: " · "))
            }, .bullet)]
        }

        if let last = prep.lastTime {
            blocks.append(.section("Last time"))
            if let headline = last.headline {
                blocks.append(.text(headline, .body))
            } else if !last.hasSummary {
                blocks.append(.text("Last time has no summary, so its decisions and action items are not known.", .body))
            }
            let source = last.inSeries ? shortDay(last.meeting.start)
                : "\(last.meeting.title) · \(shortDay(last.meeting.start))" + (last.with.isEmpty ? "" : " · with \(ListFormatter.localizedString(byJoining: last.with))")
            blocks.append(.text(source, .secondary))
            if !last.decisions.isEmpty {
                blocks += [.section("Decisions"), .list(last.decisions.map { ExportItem($0.text, trailing: $0.at.map { clockText($0, long: $0 >= 3600) }) }, .bullet)]
                if last.moreDecisions > 0 { blocks.append(.text("and \(last.moreDecisions) more", .secondary)) }
            }
            if !last.items.isEmpty || last.absent > 0 {
                blocks.append(.section("Action items from last time"))
                if !last.items.isEmpty {
                    blocks.append(.list(last.items.map { i in
                        ExportItem(i.task, detail: i.isOwners ? "You" : i.owner, trailing: i.state.map { $0 == .done ? Self.doneWord : Self.openWord },
                                   done: i.state == .done)
                    }, .check))
                }
                if last.moreItems > 0 { blocks.append(.text("and \(last.moreItems) more", .secondary)) }
                if last.absent > 0 {
                    blocks.append(.text("Not shown: \(last.absent) \(last.absent == 1 ? "item of a person who is" : "items of people who are") not invited to this meeting.", .secondary))
                }
                if last.items.contains(where: { $0.state == nil }) {
                    blocks.append(.text("Only your own tasks have a known state.", .note))
                }
            }
        }

        if !prep.tasksKnown {
            blocks += [.section("You promised"), .text("Your tasks could not be read, so this page shows none of them and no state of your action items.", .body)]
        } else if !prep.promises.isEmpty {
            blocks += [.section("You promised"), .list(prep.promises.map { p in
                let c = p.commitment
                let detail = [c.to.map { "For \($0)" }, c.callTitle.map { "\($0), \(shortDay(c.madeAt))" }].compactMap { $0 }.joined(separator: " · ")
                return ExportItem(c.text, detail: detail.nonBlank, trailing: c.due.map { "Due \(shortDay($0))" }, done: c.done != nil)
            }, .check)]
            if prep.morePromises > 0 { blocks.append(.text("and \(prep.morePromises) more", .secondary)) }
        }

        if let s = prep.series {
            blocks += [.section("The series"),
                       .text("Recorded \(s.meetings) times since \(shortDay(s.since)); this one is planned for \(AnalyticsFindings.duration(meeting.end.timeIntervalSince(meeting.start))).", .body)]
            func usual(_ range: String, _ u: MeetingAnalytics.Usual) -> String { u.isFirm ? "usually \(range)" : "\(range) in \(u.samples) meetings so far" }
            var tiles: [ExportTile] = []
            if let u = s.length {
                tiles.append(ExportTile(AnalyticsFindings.duration(u.median), u.isFirm ? "Usual length" : "Length", note: usual(MeetingFindings.range(.length, u), u)))
            }
            if let u = s.ownerShare {
                tiles.append(ExportTile(Self.percent(u.median), "Your talk share", note: usual(MeetingFindings.range(.talkShare, u), u)))
            }
            if s.planned > 0 {
                tiles.append(ExportTile("\(s.ranOver) of \(s.planned)", "Recording ended late", note: "by 5 min or more"))
                tiles.append(ExportTile("\(s.joinedLate) of \(s.planned)", "Recording began late", note: "by 5 min or more"))
            }
            if !tiles.isEmpty { blocks.append(.tiles(tiles)) }
            if !s.earlier.isEmpty {
                blocks.append(.list(s.earlier.map { ExportItem($0.line, trailing: shortDay($0.start)) }, .bullet))
                if s.moreEarlier > 0 { blocks.append(.text("and \(s.moreEarlier) earlier", .secondary)) }
            }
        }

        var subtitle = [whenText(platform: meeting.platform?.displayName, start: meeting.start, end: meeting.end)]
        if let kind = prep.kind { subtitle.append(kind) }
        let document = ExportDocument(eyebrow: "Before this meeting", title: meeting.title, subtitle: subtitle, blocks: blocks, footer: exportFooter(meeting.title))
        return ExportResult(name: ExportFileName.clean("\(stamp(meeting.start)) \(meeting.title) - Before this meeting"), content: .document(document))
    }
}

// MARK: Parts of the meeting

private extension ChatTools {
    static let doneWord = "Done"
    static let openWord = "Open"

    /// A written meeting that is still here: `records` holds no other.
    func written(_ id: String) -> CallRecord? { records.first { $0.id == id } }

    func fileName(_ r: CallRecord, _ suffix: String = "") -> String {
        ExportFileName.clean("\(stamp(r.start)) \(r.title)\(suffix)")
    }

    /// "2026-12-12", in the Mac's time zone, so a file name sorts by day.
    func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// "Zoom · Friday, Dec 12, 2026, 10:00 – 10:30 AM": a whole date, since a file outlives "today".
    func whenText(platform: String?, start: Date, end: Date) -> String {
        let day = start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year())
        let range = (start..<max(end, start)).formatted(.interval.hour().minute())
        return [platform, "\(day), \(range)"].compactMap { $0 }.joined(separator: " · ")
    }

    func subtitle(_ r: CallRecord) -> [String] {
        let about = [r.isNotesOnly ? "From Gemini notes" : nil, r.kind?.nonBlank].compactMap { $0 } + r.tags
        return [whenText(platform: r.platform.displayName, start: r.start, end: r.end)] + (about.isEmpty ? [] : [about.joined(separator: " · ")])
    }

    func lanes(_ r: CallRecord) -> [SpeakerLanes.Lane] {
        SpeakerLanes.make(r, names: MarkdownWriter.displayNames(r), ownerName: owner)
    }

    /// A voice is the owner's only when the owner named it so, under any name they have had.
    func isOwnerVoice(_ key: String, in r: CallRecord) -> Bool {
        r.speakerNames[key].map(ownerIdentity.isOwner) ?? false
    }

    func transcriptLines(_ r: CallRecord) -> [ExportLine] {
        let names = MarkdownWriter.displayNames(r)
        let identity = ownerIdentity
        let long = r.isLongCall
        return Transcript.interleaved(r.utterances).map { u in
            ExportLine(time: clockText(u.start, long: long), speaker: names[u.speakerKey] ?? u.speakerKey, text: u.text,
                       isOwner: r.speakerNames[u.speakerKey].map(identity.isOwner) ?? false)
        }
    }

    /// The invited entries, an address as the saved person's name with the address under it.
    func invitedRows(_ r: CallRecord) -> [(name: String, email: String?)] {
        let directory = fullDirectory.with(invitees: r.invitees)
        return r.attendees.map { a in
            guard a.contains("@") else { return (a, nil) }
            let name = directory.link(for: a)
            return (name ?? a, name == nil ? nil : a)
        }
    }

    /// The meeting's action items in its own order. An item has no state of its own: only the owner's task from
    /// this call gives one (`MeetingPrep.items`, the prep page's rule), so another person's item has none.
    func actionItemRows(_ r: CallRecord) -> [(task: String, owner: String?, state: String?)] {
        let tasks = paths.flatMap { CommitmentBook.peek(in: $0.commitments) }?.items ?? []
        let rated = MeetingPrep.items(of: r, owner: owner, invite: MeetingPrep.Invite([]), directory: fullDirectory, commitments: tasks).items
        let byID = Dictionary(rated.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return r.actionItems.indices.map { i in
            let item = byID["\(r.id).\(i)"]
            let state = item?.state.map { $0 == .done ? Self.doneWord : Self.openWord }
            let who = r.actionItems[i].owner?.nonBlank ?? (item?.isOwners == true ? owner : nil)
            return (r.actionItems[i].task, who, state)
        }
    }

    /// The owner's points as the Summary tab has them: discussed here, still open for this meeting, carried, and
    /// the open ones that came up here.
    func pointBlocks(_ r: CallRecord, long: Bool) -> [ExportBlock] {
        guard let book else { return [] }
        let discussed = book.discussed(in: r.id)
        let leftOpen = book.leftOpen(in: r.id, record: r)
        let carried = book.visible.filter { $0.isOpen && ($0.carried ?? []).contains(r.id) }
        let mentioned = book.mentioned(in: r.id)
        var items: [ExportItem] = discussed.map { p in
            let d = p.done
            let said = d?.quote.map { "\u{201C}\($0)\u{201D}" } ?? (d?.byOwner == true ? "Marked done" : "Discussed")
            return ExportItem(p.text, detail: said, trailing: d?.at.map { clockText($0, long: long) }, done: true)
        }
        items += leftOpen.map { ExportItem($0.text, detail: book.checked.contains(r.id) ? "Not raised in this meeting. Still open" : "Still open") }
        items += carried.map { p in
            ExportItem(p.text, detail: p.isForPerson && p.meeting?.calls?.contains(r.id) == true
                       ? "Not raised: moved to next time you see \(SeriesNamesCore.first(p.personName ?? "them"))"
                       : "Not discussed: carried to the next meeting")
        }
        var out: [ExportBlock] = items.isEmpty ? [] : [.section("Your points"), .list(items, .check)]
        if !mentioned.isEmpty {
            let missed = NextTimeRules.ownerMissed(r)
            out += [.section(MentionWords.label(r)), .list(mentioned.map { p in
                let still = missed ? "Still open" : MentionWords.still(p, in: r)
                let quote = p.mentions?.first { $0.callID == r.id }.map { ": \u{201C}\($0.quote)\u{201D}" } ?? ""
                return ExportItem(p.text, detail: still + quote)
            }, .check)]
        }
        return out
    }

    func summaryBlocks(_ markdown: String, headings: Bool = true) -> [ExportBlock] {
        SummaryBlock.parse(markdown).map { b in
            switch b {
            case .paragraph(let t): .text(plain(t), .body)
            case .heading(let t): headings ? .subsection(plain(t)) : .text(plain(t), .body)
            case .bullets(let items): .list(items.map { ExportItem(plain($0)) }, .bullet)
            }
        }
    }
}

/// "5:00", or "1:02:33" in a meeting of an hour or more, as the page's times.
private func clockText(_ seconds: TimeInterval, long: Bool) -> String {
    let s = Int(max(0, seconds))
    return long || s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// The text of inline Markdown, as the page draws it: "**Friday**" is "Friday".
private func plain(_ markdown: String) -> String {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: markdown, options: options)).map { String($0.characters) } ?? markdown
}

private extension CallRecord {
    var isLongCall: Bool { end.timeIntervalSince(start) >= 3600 || (utterances.last?.end ?? 0) >= 3600 }
}

private func sentenceCase(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

// MARK: The Analytics tab

/// The Analytics tab in blocks: what stood out, the figures, the meeting against the usual, talk time, the flow,
/// delivery, participation, outcomes, and screens. A number the call cannot give has no cell or line. The coach's
/// rating and the cost are left out.
private struct AnalyticsExport {
    let a: MeetingAnalytics
    let record: CallRecord
    let long: Bool

    /// At most this many speakers have a row, as on the tab.
    static let shownSpeakers = 12

    /// "You" for the owner in a sentence, as the tab says it.
    private var names: [String: String] {
        var out: [String: String] = [:]
        for s in a.speakers where out[s.id] == nil { out[s.id] = s.isOwner ? "You" : s.name }
        return out
    }

    private func said(_ s: MeetingFindings.Sentence) -> String { sentenceCase(s.said { names[$0] ?? $0 }) }
    private var shown: [MeetingAnalytics.Speaker] { Array(a.speakers.prefix(Self.shownSpeakers)) }

    private func time(_ at: TimeInterval) -> String { clockText(at, long: long) }

    var tiles: [ExportTile] {
        var out = [ExportTile(AnalyticsFindings.duration(a.facts.values[.length] ?? 0), "Length", note: lengthNote)]
        out.append(ExportTile("\(a.speakers.count)", "People who spoke", note: peopleNote))
        if let share = a.ownerShare {
            if a.byWords {
                out.append(ExportTile(ChatTools.percent(share), "Your share of the words", note: "by words, from Gemini's notes"))
            } else {
                let usual = a.owner.flatMap { a.baselines.person($0.id)?[.talkShare]?.usual }.flatMap { $0.isFirm ? $0 : nil }
                out.append(ExportTile(ChatTools.percent(share), "Your talk share", note: usual.map { "usually \(MeetingFindings.range(.talkShare, $0))" }))
            }
        }
        if let decisions = a.facts.values[.decisions], let items = a.facts.values[.actionItems] {
            let tasks = a.outcomes?.tasks.count ?? 0
            out.append(ExportTile("\(Int(decisions)) · \(Int(items))", "Decisions · action items",
                                  note: tasks == 0 ? nil : "\(tasks) of them \(tasks == 1 ? "is your task" : "are your tasks")"))
        }
        return out
    }

    private var lengthNote: String? {
        if let s = a.baselines.schedule {
            return s.ranOver ? "\(MeetingFindings.span(s.overrun)) past plan" : "planned \(AnalyticsFindings.duration(s.plannedLength))"
        }
        guard let usual = a.baselines.meeting[.length]?.usual, usual.isFirm else { return nil }
        return "usually \(MeetingFindings.range(.length, usual))"
    }

    private var peopleNote: String? {
        let unnamed = a.speakers.filter(\.isUnknown).count
        guard let p = a.participation else { return unnamed > 0 ? "\(unnamed) with no name yet" : nil }
        return p.isMatched && unnamed == 0 ? "\(p.spoke.count) of \(p.invited.count) invited" : "\(p.invited.count) invited"
    }

    var blocks: [ExportBlock] {
        var out = standouts
        let b = a.baselines
        if b.meeting.context != nil || b.schedule != nil || b.trends != nil { out += usual }
        if !a.speakers.isEmpty, a.byWords {
            out += words
        } else if !a.speakers.isEmpty {
            out += talkTime + flow + delivery
        }
        if let p = a.participation { out += participation(p) }
        if let o = a.outcomes { out += outcomes(o) }
        if let s = a.screens { out += screens(s) }
        return out
    }

    // MARK: Groups

    private var standouts: [ExportBlock] {
        let b = a.baselines
        // The coach's rating is never in a meeting's export.
        let list = b.standouts.filter { !$0.id.hasSuffix(".\(MeetingMetric.value.rawValue)") }
        guard !list.isEmpty else {
            return [.section("What stood out"), .text(b.hasFirmHistory ? "Nothing unusual in this call."
                                                      : "Not enough history yet: a number is called unusual only against 5 or more earlier meetings like this one.", .body)]
        }
        return [.section("What stood out"), .list(list.map { s in
            var trailing: String?
            if case .moment(let at) = s.evidence { trailing = time(at) }
            return ExportItem(said(MeetingFindings.Sentence(subject: s.subject, s.text)), trailing: trailing)
        }, .bullet)]
    }

    private static let metrics: [(MeetingMetric, String)] = [
        (.length, "Length"), (.voices, "People who spoke"), (.decisions, "Decisions"), (.actionItems, "Action items"),
        (.screens, "Screens shared"), (.silenceShare, "Silence"), (.wordsPerMinute, "Words a minute, everyone"),
    ]

    private var usual: [ExportBlock] {
        let b = a.baselines
        var out: [ExportBlock] = [.section("Against the usual")]
        if let context = b.meeting.context {
            let facts = Self.metrics.compactMap { metric, title -> ExportFact? in
                guard let reading = b.meeting[metric], let u = reading.usual, !(reading.value == 0 && u.low == 0 && u.high == 0) else { return nil }
                let range = u.isFirm ? "usually \(MeetingFindings.range(metric, u))" : "\(MeetingFindings.range(metric, u)) in \(u.samples) meetings so far"
                return ExportFact(title, "\(value(metric, reading.value)) · \(range)")
            }
            if !facts.isEmpty { out += [.text(MeetingFindings.compared(context), .body), .facts(facts)] }
        }
        if let s = b.schedule {
            let planned = (s.plannedStart..<s.plannedEnd).formatted(.interval.hour().minute())
            out.append(.text("Planned \(planned) · \(MeetingFindings.joined(s)) · \(MeetingFindings.ended(s))", .body))
        }
        if let t = b.trends {
            var charts: [ExportChart] = []
            if !t.talkShare.isEmpty {
                charts.append(ExportChart(title: "Your talk share", points: t.talkShare.map { ExportPoint($0.date, $0.value * 100) }, unit: "%"))
            }
            if !t.length.isEmpty {
                charts.append(ExportChart(title: "Length", points: t.length.map { ExportPoint($0.date, $0.value / 60) }, unit: "min"))
            }
            if !charts.isEmpty {
                let n = t.context.meetings
                charts[0].caption = "\(n) earlier \(n == 1 ? "meeting" : "meetings") \(t.context.label) and this call, oldest first."
                out.append(.charts(charts))
            }
        }
        return out.count > 1 ? out : []
    }

    private func value(_ metric: MeetingMetric, _ v: Double) -> String {
        switch metric {
        case .length: AnalyticsFindings.duration(v)
        case .silenceShare: ChatTools.percent(v)
        default: "\(Int(v.rounded()))"
        }
    }

    private var words: [ExportBlock] {
        let rows = shown.map { s -> [ExportCell] in
            [.text(s.name), .number(Double(s.words), decimals: 0), .text(ChatTools.percent(s.share)), .number(Double(s.questions), decimals: 0),
             .number(Double(s.turns), decimals: 0)]
        }
        return [.section("Words"),
                .text("By words. This meeting was not recorded: its transcript is Gemini's, so there is no talk time, pace, or flow.", .secondary),
                .table(ExportTable(columns: [ExportColumn("Name", weight: 2), ExportColumn("Words", trailing: true), ExportColumn("Share", trailing: true),
                                             ExportColumn("Questions", trailing: true), ExportColumn("Turns", trailing: true)], rows: rows))] + moreVoices
    }

    private var moreVoices: [ExportBlock] {
        let rest = a.speakers.dropFirst(Self.shownSpeakers)
        guard !rest.isEmpty else { return [] }
        let share = rest.reduce(0) { $0 + $1.share }
        return [.text("+\(rest.count) more \(rest.count == 1 ? "voice" : "voices") with \(ChatTools.percent(share)) of the talk", .note)]
    }

    private var talkTime: [ExportBlock] {
        var out: [ExportBlock] = [.section("Talk time")]
        if let finding = MeetingFindings.talk(a) { out.append(.text(said(finding), .body)) }
        if let owner = a.owner, a.speakers.count > 1, owner.seconds > 0 {
            out.append(.facts([ExportFact("You against the rest", "\(MeetingFindings.span(owner.seconds)) of \(MeetingFindings.span(a.speechSeconds))")]))
        }
        let peak = max(a.speakers.map(\.seconds).max() ?? 1, 1)
        out.append(.bars(shown.map { s in
            ExportBar(s.name, value: "\(MeetingFindings.span(s.seconds)) · \(ChatTools.percent(s.share))", fraction: s.seconds / peak, strong: s.isOwner)
        }))
        out += moreVoices
        let usual = shown.compactMap { s -> ExportFact? in
            guard !s.isUnknown, let b = a.baselines.person(s.id), let context = b.context, let r = b[.talkShare], let u = r.usual else { return nil }
            return ExportFact(s.name, sentenceCase(MeetingFindings.usually(.talkShare, u, context: context, value: r.value)))
        }
        if !usual.isEmpty { out.append(.facts(usual)) }
        return out
    }

    private var flow: [ExportBlock] {
        var out: [ExportBlock] = [.section("Conversation flow")]
        if let finding = MeetingFindings.flow(a) { out.append(.text(said(finding), .body)) }
        let measured = a.flow?.crossTalkMeasured == true
        let owned = a.owner != nil
        var columns = [ExportColumn("Name", weight: 2), ExportColumn("Turns", trailing: true), ExportColumn("Typical turn", trailing: true),
                       ExportColumn("Longest turn", trailing: true), ExportColumn("Answers after", trailing: true)]
        if measured { columns += [ExportColumn(owned ? "Cut in on you" : "Cut in", trailing: true), ExportColumn(owned ? "You cut in" : "Was cut off", trailing: true)] }
        let rows = shown.map { s -> [ExportCell] in
            var row: [ExportCell] = [.text(s.name), .number(Double(s.turns), decimals: 0), .text(MeetingFindings.span(s.averageTurn)),
                                     s.longestTurn.map { .text("\(MeetingFindings.span($0.seconds)) at \(time($0.start))") } ?? .empty,
                                     s.medianResponse.map { .text(MeetingFindings.pause($0)) } ?? .empty]
            if measured {
                // With the owner in the call, both columns are about the owner and one other person; the owner's row is the total.
                func cut(onOwner: Bool) -> ExportCell {
                    let made = owned && s.isOwner ? !onOwner : onOwner
                    guard let count = made ? s.interruptionsMade : s.interruptionsReceived, !owned || s.isOwner || !s.id.hasPrefix("me:") else { return .empty }
                    return .number(Double(count), decimals: 0)
                }
                row += [cut(onOwner: true), cut(onOwner: false)]
            }
            return row
        }
        out.append(.table(ExportTable(columns: columns, rows: rows)))
        out += moreVoices
        if let f = a.flow {
            out.append(.text(f.crossTalkMeasured
                             ? "Cut-ins and talking at once are measured between your microphone and the call. People in the call who talk over each other are not measured."
                             : "Cut-ins and talking at once are not measured in this call: every voice is on one audio track.", .note))
            var facts: [ExportFact] = []
            if f.crossTalkMeasured {
                facts.append(ExportFact("Talked at once", f.overlapCount == 0 ? "0 times" : "\(f.overlapCount) times, \(MeetingFindings.span(f.overlapSeconds)) in all"))
            }
            if let gap = f.medianResponse { facts.append(ExportFact("Before an answer, at the median", MeetingFindings.pause(gap))) }
            facts.append(ExportFact("Silence", "\(MeetingFindings.span(f.silenceSeconds)), \(ChatTools.percent(f.silenceShare)) of the call"))
            if let longest = f.longestSilence { facts.append(ExportFact("The longest silence", "\(MeetingFindings.span(longest.seconds)) at \(time(longest.start))")) }
            out.append(.facts(facts))
            if f.crossTalkMeasured, !f.interruptions.isEmpty {
                let name = { (id: String) in a.speaker(id)?.name ?? id }
                out += [.subsection("Cut-ins between you and others"), .list(f.interruptions.prefix(6).map { c in
                    ExportItem("\(name(c.by)) cut in on \(name(c.of))", trailing: "\(c.count)×")
                }, .bullet)]
            }
        }
        return out
    }

    private var delivery: [ExportBlock] {
        var out: [ExportBlock] = [.section("Delivery")]
        if let finding = MeetingFindings.delivery(a) { out.append(.text(said(finding), .body)) }
        let rows = shown.map { s -> [ExportCell] in
            [.text(s.name), .number(Double(s.words), decimals: 0), s.wordsPerMinute.map { .number($0.rounded(), decimals: 0) } ?? .empty,
             s.fillersPerMinute.map { .number($0, decimals: 1) } ?? .empty, .number(Double(s.questions), decimals: 0)]
        }
        out.append(.table(ExportTable(columns: [ExportColumn("Name", weight: 2), ExportColumn("Words", trailing: true), ExportColumn("Words a minute", trailing: true),
                                                ExportColumn("Fillers a minute", trailing: true), ExportColumn("Questions", trailing: true)], rows: rows)))
        return out + moreVoices
    }

    private func participation(_ p: MeetingAnalytics.Participation) -> [ExportBlock] {
        let silent = p.didNotSpeak, unsure = p.unnamedVoices > 0 ? p.withoutVoice : []
        func list(_ title: String, _ attendees: [MeetingAnalytics.Participation.Attendee]) -> ExportFact {
            ExportFact("\(title) · \(attendees.count)", attendees.map(\.label).joined(separator: ", "))
        }
        var facts: [ExportFact] = []
        if !p.spoke.isEmpty { facts.append(list("Spoke", p.spoke)) }
        if !silent.isEmpty { facts.append(list("Did not speak", silent)) }
        if !unsure.isEmpty { facts.append(list("No voice with their name", unsure)) }
        if !p.notMatched.isEmpty { facts.append(list("Invited (not matched)", p.notMatched)) }
        if !p.unmatchedSpeakers.isEmpty {
            let title = p.isMatched ? "Spoke with no invite" : "Spoke, and not matched to an invited entry"
            facts.append(ExportFact("\(title) · \(p.unmatchedSpeakers.count)", p.unmatchedSpeakers.map { a.speaker($0)?.name ?? $0 }.joined(separator: ", ")))
        }
        return [.section("Participation"), .text(MeetingFindings.participation(p), .body)] + (facts.isEmpty ? [] : [.facts(facts)])
    }

    private func outcomes(_ o: MeetingAnalytics.Outcomes) -> [ExportBlock] {
        var out: [ExportBlock] = [.section("Outcomes"), .text(MeetingFindings.outcomes(o), .body)]
        if !o.owners.isEmpty {
            out.append(.list(o.owners.map { owner in
                ExportItem(owner.name ?? "No owner", detail: owner.tasks.joined(separator: "; "),
                           trailing: "\(owner.tasks.count) \(owner.tasks.count == 1 ? "item" : "items")")
            }, .bullet))
        }
        if !o.tasks.isEmpty {
            let done = o.tasks.filter(\.done).count, all = o.tasks.count
            out.append(.text("\(all) of your tasks \(all == 1 ? "comes" : "come") from this call; \(done == all ? (all == 1 ? "it is done" : "all are done") : "\(done) done").", .secondary))
        }
        return out
    }

    private func screens(_ s: MeetingAnalytics.Screens) -> [ExportBlock] {
        let rows = s.presenters.map { p -> [ExportCell] in
            [p.name.map(ExportCell.text) ?? .text("No name shown"), .number(Double(p.screens), decimals: 0), .number(Double(p.sessions), decimals: 0),
             p.seconds >= 1 ? .text(MeetingFindings.span(p.seconds)) : .empty, .text(time(p.first))]
        }
        return [.section("Screens"), .text(said(MeetingFindings.screens(s)), .body),
                .table(ExportTable(columns: [ExportColumn("Presenter", weight: 2), ExportColumn("Screens", trailing: true), ExportColumn("Times", trailing: true),
                                             ExportColumn("Time shared", trailing: true), ExportColumn("First", trailing: true)], rows: rows))]
    }
}
