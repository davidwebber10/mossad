import Foundation

/// The Tasks, Bookmarks, and Shares pages as files: the same reads as the `commitments`, `bookmarks`, and `shares`
/// tools, with the page's own groups and words.
extension ChatTools {
    // MARK: Tasks

    func exportTasks(table: Bool) -> ExportResult? {
        guard let paths, let book = CommitmentBook.peek(in: paths.commitments) else { return nil }
        let visible = exportShown(book.visible)
        guard !visible.isEmpty else { return nil }
        let groups = CommitmentGroup.make(visible, now: now)
        let name = ExportFileName.make("Tasks \(Self.exportFileDay(now))")
        if table { return ExportResult(name: name, content: .table(tasksTable(groups))) }

        let open = visible.filter { $0.done == nil }.count
        let overdue = visible.filter { $0.status(now: now) == .overdue }.count
        let done = visible.count - open
        var blocks: [ExportBlock] = []
        for group in groups {
            blocks.append(.section(group.kind.title))
            if group.kind == .noDate {
                for person in CommitmentPersonGroup.make(group.items) {
                    blocks.append(.subsection(person.name ?? "No one named"))
                    blocks.append(.list(person.items.map { taskItem($0, showPerson: false) }, .check))
                }
            } else {
                blocks.append(.list(group.items.map { taskItem($0, showPerson: true) }, .check))
            }
        }
        let subtitle = open == 0 ? "Nothing open" : "\(open) open" + (overdue > 0 ? " · \(overdue) overdue" : "")
        let document = ExportDocument(eyebrow: "Tasks", title: "Tasks", subtitle: [subtitle],
                                      tiles: [ExportTile("\(open)", "open"), ExportTile("\(overdue)", "overdue"), ExportTile("\(done)", "done")],
                                      blocks: blocks, footer: exportFooter("Tasks"))
        return ExportResult(name: name, content: .document(document))
    }

    private func tasksTable(_ groups: [CommitmentGroup]) -> ExportTable {
        let columns = ["Task", "Group", "To", "Meeting", "Said on", "Due", "Done", "Quote"].map { ExportColumn($0) }
        let rows: [[ExportCell]] = groups.flatMap { group in
            group.items.map { c in
                [.text(c.text), .text(group.kind.title), Self.exportTextCell(c.to?.nonBlank), Self.exportTextCell(c.callTitle),
                 .dateTime(c.callTitle == nil ? c.created : c.madeAt), c.due.map { .date($0) } ?? .empty,
                 c.done.map { .dateTime($0) } ?? .empty, Self.exportTextCell(c.quote)]
            }
        }
        return ExportTable(columns: columns, rows: rows)
    }

    /// A row as the Tasks page draws it: the task, then whom it is for and where, and when it is due on the right.
    private func taskItem(_ c: Commitment, showPerson: Bool) -> ExportItem {
        ExportItem(c.text, detail: c.detailWords(showPerson: showPerson, showSource: true).nonBlank,
                   trailing: c.doneWords() ?? c.dueWords(now: now), done: c.done != nil)
    }

    // MARK: Bookmarks

    func exportBookmarks(table: Bool) -> ExportResult? {
        let groups = BookmarkIndex.groups(records)
        let total = BookmarkIndex.count(groups)
        guard total > 0 else { return nil }
        let name = ExportFileName.make("Bookmarks \(Self.exportFileDay(now))")
        if table {
            let columns = ["Meeting", "Meeting start", "Bookmark time", "At", "Seconds", "Note", "Speaker", "What was said"].map { ExportColumn($0) }
            let rows: [[ExportCell]] = groups.flatMap { g in
                g.bookmarks.map { b in
                    [.text(g.title), .dateTime(g.start), .dateTime(b.time), .text(Self.exportClock(b.offset)), .number(b.offset.rounded(), decimals: 0),
                     Self.exportTextCell(b.note), Self.exportTextCell(b.said?.speaker), Self.exportTextCell(b.said?.text)]
                }
            }
            return ExportResult(name: name, content: .table(ExportTable(columns: columns, rows: rows)))
        }

        var blocks: [ExportBlock] = []
        for g in groups {
            blocks.append(.subsection(g.title))
            blocks.append(.text(g.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()), .secondary))
            for b in g.bookmarks {
                blocks.append(.list([ExportItem(b.note ?? "No note", detail: b.time.formatted(date: .omitted, time: .shortened),
                                                trailing: Self.exportClock(b.offset))], .bullet))
                if let said = b.said { blocks.append(.quote(ExportQuote(said.text, by: said.speaker, at: Self.exportClock(b.offset)))) }
            }
        }
        let noun = total == 1 ? "bookmark" : "bookmarks"
        let meetings = groups.count == 1 ? "meeting" : "meetings"
        let document = ExportDocument(eyebrow: "Bookmarks", title: "Bookmarks", subtitle: ["\(total) \(noun) in \(groups.count) \(meetings)"],
                                      tiles: [ExportTile("\(total)", noun), ExportTile("\(groups.count)", meetings)],
                                      blocks: blocks, footer: exportFooter("Bookmarks"))
        return ExportResult(name: name, content: .document(document))
    }

    // MARK: Shares

    /// Only what the Shares page says: this Mac's book joined with the server's rows as the page last read them, and
    /// never the token, the link, the PIN, or the server's id. The views are counted by the server only, so their
    /// column is there only with its rows.
    func exportShares(remote: [ServerShare]? = nil) -> ExportResult? {
        guard let paths else { return nil }
        let url = paths.shares.appendingPathComponent(ShareBook.fileName)
        // Only read: a damaged file stays where it is for the app.
        let book = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.callRecord.decode(ShareBook.self, from: $0) }
        guard book != nil || remote != nil else { return nil }
        let ids = exportCallIDs
        // A share of a meeting that is gone is left out; one made on another Mac has no meeting here to ask.
        let rows = ShareRows.make(links: book?.links ?? [], remote: remote, now: now).filter { $0.link.map { ids.contains($0.callID) } ?? true }
        guard !rows.isEmpty else { return nil }
        let starts = Dictionary(records.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        var columns = ["Meeting", "Meeting date", "Created", "Expires", "Expiry", "Has a PIN", "Shows"].map { ExportColumn($0) }
        if remote != nil { columns.append(ExportColumn("Views", trailing: true)) }
        let cells: [[ExportCell]] = rows.map { row in
            let pin: Bool = switch row.pin {
            case .off: false
            case .on, .unknown, .locked: true
            }
            let shows = row.link.map { o in
                [o.options.summary ? "summary" : nil, o.options.transcript ? "transcript" : nil, o.options.recording ? "recording" : nil]
                    .compactMap { $0 }.joined(separator: ", ")
            }
            var line: [ExportCell] = [.text(row.title), row.link.flatMap { starts[$0.callID] }.map { .dateTime($0) } ?? .empty, .dateTime(row.created),
                                      row.expires.map { .dateTime($0) } ?? .empty, .text(row.expiryText(now: now)), .text(pin ? "Yes" : "No"),
                                      Self.exportTextCell(shows.map { $0.prefix(1).uppercased() + $0.dropFirst() })]
            if remote != nil { line.append(row.remote.map { .number(Double($0.views), decimals: 0) } ?? .empty) }
            return line
        }
        return ExportResult(name: ExportFileName.make("Shares \(Self.exportFileDay(now))"), content: .table(ExportTable(columns: columns, rows: cells)))
    }

    // MARK: Shared

    /// The meetings an export may name. A task or a share of any other call (in a Delete, or moved to another
    /// profile) is not on its page; a task said in no meeting stays.
    var exportCallIDs: Set<String> { Set(records.map(\.id)) }

    func exportShown(_ tasks: [Commitment]) -> [Commitment] {
        let ids = exportCallIDs
        return tasks.filter { $0.callID.map(ids.contains) ?? true }
    }

    /// "2026-12-17", the day of a file's name.
    static func exportFileDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// "6:50", or "1:02:03" from an hour: the place in the call as the page shows it.
    static func exportClock(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func exportTextCell(_ text: String?) -> ExportCell { text?.nonBlank.map { .text($0) } ?? .empty }
}
