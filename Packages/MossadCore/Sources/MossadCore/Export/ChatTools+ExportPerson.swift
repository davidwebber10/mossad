import Foundation

/// What the person page adds to the profile PDF, as blocks: a step between the page's one maker
/// (`ChatTools.personPage`) and the document.
struct PersonExportExtras: Equatable, Sendable {
    var archetype: String?
    var line: String?
    var superpower: String?
    var kryptonite: String?
    var weeks: ExportWeeks?
    var read: ExportRead?
    var dials: [ExportDial]
    /// "You and Sam": the sentences, the talk split of the 1:1s, and the two tiles.
    var pairs: [ExportPair]
    var talk: ExportSplit?
    var cutIns: ExportTile?
    var questions: ExportTile?
    var tiles: [ExportTile] { [cutIns, questions].compactMap { $0 } }
    /// Each line with its day as `trailing`.
    var smallTalk: [ExportItem]
    var phrases: [ExportPhrase]

    init(archetype: String? = nil, line: String? = nil, superpower: String? = nil, kryptonite: String? = nil, weeks: ExportWeeks? = nil,
                read: ExportRead? = nil, dials: [ExportDial] = [], pairs: [ExportPair] = [], talk: ExportSplit? = nil, cutIns: ExportTile? = nil, questions: ExportTile? = nil,
                smallTalk: [ExportItem] = [], phrases: [ExportPhrase] = []) {
        self.archetype = archetype
        self.line = line
        self.superpower = superpower
        self.kryptonite = kryptonite
        self.weeks = weeks
        self.read = read
        self.dials = dials
        self.pairs = pairs
        self.talk = talk
        self.cutIns = cutIns
        self.questions = questions
        self.smallTalk = smallTalk
        self.phrases = phrases
    }
}

/// The person page as a file: the profile PDF, the Meetings tab as a CSV, and the People list as a CSV. Each fact is
/// read as `read_person` reads it, by the page's own rules; a group with nothing to show is left out, and a value
/// that is not known is left out of the PDF and is an empty cell in a CSV.
extension ChatTools {
    private static let personMeetingRows = 200

    /// The person a page shows: a saved person on a sure match, else the People list's voice of that name.
    private struct PersonSubject {
        var name: String
        var id: String?
        var person: Person?
        var isOwner: Bool
        /// The voice profile of the People list, for the addresses of a voice with no saved person.
        var voice: VoiceProfile?
        var first: String { PersonNames.first(name) }
    }

    private func personSubject(_ item: String) -> PersonSubject? {
        if let p = person(item) {
            return PersonSubject(name: p.displayName, id: p.id.rawValue, person: p, isOwner: p.isOwner, voice: profiles.first { $0.name == p.displayName })
        }
        guard let q = item.nonBlank,
              let voice = profiles.first(where: { $0.name == q }) ?? profiles.first(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame })
        else { return nil }
        // As the page does: the person of that voice's name, the first one when two have it.
        let id = PeopleStore.id(forVoiceName: voice.name, isOwner: voice.isOwner, in: savedPeople)
        return PersonSubject(name: voice.name, id: id?.rawValue, person: id.flatMap { saved.person($0.rawValue) }, isOwner: voice.isOwner, voice: voice)
    }

    // MARK: The profile

    /// `extras`: nil makes them from the person page's own maker, which is what every export does; a test of the
    /// document's order and breaks gives its own.
    func exportPersonProfile(_ item: String, extras given: PersonExportExtras? = nil) -> ExportResult? {
        guard let s = personSubject(item) else { return nil }
        let extras = given ?? personExportExtras(id: s.id, name: s.name, isOwner: s.isOwner)
        let name = s.name, first = s.first, isOwner = s.isOwner
        // Two saved people with this name: what is kept by the name can be the other one's.
        let shared = Self.sharedName(name, in: savedPeople)
        let showsRead = !shared && coachPeople.showsRead(of: s.id, shows: personaTraits)
        let coach = shownProfile
        let commitments = exportShown(paths.flatMap { CommitmentBook.peek(in: $0.commitments) }?.visible ?? [])
        let list = PersonMeetings(records: records, name: name, isOwner: isOwner, people: filterPeople, now: now)
        let stats = PersonStatistics.compute(records)[name] ?? PersonStats()
        let relation = isOwner ? nil : personRelation(name: name, id: s.id, commitments: commitments)
        let read = isOwner || shared ? nil : s.id.flatMap(shownRead)

        // What the page read about this one person shows only for a sure person who keeps a read; of the page's new
        // parts the Pulse alone, a count of meetings, shows for everybody but the owner.
        let off = s.id.map { coachPeople.notProfiled.contains(coachPeople.canonical($0)) } ?? false
        let sure = !isOwner && !shared && !off
        let reads = sure && showsRead
        let coachRead = reads ? extras.read.flatMap { $0.isEmpty ? nil : $0 } : nil

        let hero = personHero(s, band: personBand(list.together, isOwner: isOwner, rows: list.rows), extras: reads ? extras : PersonExportExtras())
        var blocks: [ExportBlock] = [.hero(hero)]
        if shared { blocks.append(.text("Two saved people have this name, so the numbers by name count both.", .note)) }

        let pulse = isOwner ? nil : extras.weeks.flatMap { $0.counts.isEmpty ? nil : $0 }
        if let pulse {
            blocks += [.section("Pulse"), .weeks(pulse)]
            // The first page is the head and the Pulse: the read opens the next one whole.
            if hero.hasPanel, coachRead != nil { blocks.append(.pageBreak) }
        }

        // The coach's read; without one, "How to present to Sam": the card, where the app shows it. A read in an
        // older style shows nowhere.
        if let coachRead {
            blocks += [.section("The coach’s read"), .read(coachRead)]
        } else if !isOwner, let card = read?.card {
            let lead = card.lines.first { $0.text == card.headline }
            var inside: [ExportBlock] = [.text(card.headline, .lead)]
            if let lead { inside.append(.text(Self.personSentence(lead.confidenceLine), .note)) }
            for line in card.lines where line.id != lead?.id {
                inside += [.text(line.kind.title, .secondary), .text(line.text, .body), .text(Self.personSentence(line.confidenceLine), .note)]
            }
            blocks += [.section("How to present to \(first)"), .card(title: nil, blocks: inside)]
        }

        // Style, the two of you, small talk, and the phrases.
        let tiles = sure ? extras.tiles : []
        if reads, extras.dials.contains(where: { $0.value != nil }) { blocks += [.section("Style"), .dials(extras.dials, name: first)] }
        if sure {
            var both: [ExportBlock] = []
            if reads, !extras.pairs.isEmpty { both.append(.pairs(extras.pairs)) }
            if let talk = extras.talk, !talk.isEmpty { both.append(.split(talk)) }
            if !tiles.isEmpty { both.append(.tiles(tiles)) }
            if !both.isEmpty { blocks += [.section("You and \(first)")] + both }
            if reads, !extras.smallTalk.isEmpty {
                blocks += [.section("Small talk"), .list(extras.smallTalk, .bullet), .text("Only what \(first) said in a call.", .note)]
            }
            if !extras.phrases.isEmpty {
                blocks += [.section("Signature phrases"), .phrases(extras.phrases),
                           .text("The words \(first) says much more often than the other people in your meetings.", .note)]
            }
        }

        // By the numbers, then the two of you together.
        var numbers: [ExportBlock] = []
        if !stats.meetings.isEmpty {
            var figures: [ExportTile] = []
            if stats.totalTalk > 0 { figures.append(ExportTile(Self.personLength(stats.totalTalk), isOwner ? "total talk time" : "\(first) talking")) }
            if let share = stats.averageShare { figures.append(ExportTile(Self.percent(share), "average talk share")) }
            figures.append(ExportTile("\(stats.actionItems.count)", "action items"))
            if let heard = stats.firstHeard { figures.append(ExportTile(heard.formatted(.dateTime.month(.abbreviated).year()), "first heard")) }
            numbers.append(.tiles(figures))
        }
        if let r = relation, r.calls > 0 {
            var facts: [ExportFact] = []
            if let slot = r.usualSlot { facts.append(ExportFact("Usual time", Self.slot(slot))) }
            facts.append(ExportFact("Open tasks for \(first)", "\(r.myCommitments.filter { $0.done == nil }.count)"))
            let bars = [("One to one", r.oneOnOne), ("In groups", r.group)].compactMap { label, b -> ExportBar? in
                guard let share = b?.share else { return nil }
                return ExportBar(label, value: Self.percent(share), fraction: share, strong: true)
            }
            numbers += [.subsection("Together"), .facts(facts)]
            if !bars.isEmpty { numbers += [.text("Your talk share", .secondary), .bars(bars)] }
        }
        if !numbers.isEmpty { blocks += [.section("By the numbers")] + numbers }

        // Topics and Often with.
        if let topics = relation?.topics, relation?.calls ?? 0 > 0, !topics.isEmpty { blocks += [.section("Topics"), .tags(topics)] }
        let often = Array(stats.oftenWith.prefix(8))
        if let most = often.first?.meetings, most > 0 {
            blocks += [.section("Often with"), .bars(often.map { co in
                ExportBar(co.name, value: "\(co.meetings) \(co.meetings == 1 ? "meeting" : "meetings")", fraction: Double(co.meetings) / Double(most))
            })]
        }

        // What you confirmed: the Knowledge tab.
        if !isOwner {
            let byID = s.id.map { coach.learnings(about: $0, people: coachPeople) } ?? []
            let confirmed = byID.isEmpty && !shared ? coach.learnings(named: name) : byID
            var knowledge: [ExportBlock] = []
            if !confirmed.isEmpty { knowledge += [.section("What you confirmed"), .list(confirmed.map { ExportItem($0.text) }, .bullet)] }
            // "How Sam thinks" in the coach's read says the same with its moments: the list of habits shows only without it.
            if coachRead == nil, let traits = read?.traits, !traits.isEmpty {
                knowledge.append(knowledge.isEmpty ? .section("How they think") : .subsection("How they think"))
                knowledge.append(.list(traits.map { ExportItem($0.statement, detail: Self.personSentence($0.confidenceLine)) }, .bullet))
            }
            blocks += knowledge
        }

        // How you two talk: the Analytics tab.
        if let r = relation, r.calls > 0 {
            blocks += personTalk(r, stats: stats, first: first, pulse: pulse != nil, cutIns: sure && extras.cutIns != nil, questions: sure && extras.questions != nil)
        }

        // The owner's own lists come last: the points for next time, then the tasks.
        if !isOwner, let id = s.id, let book = paths.flatMap({ NextTimeBook.peek(in: $0.nextTime) }) {
            let points = book.points(forPerson: id, people: savedPeople).filter(\.isOpen)
            if !points.isEmpty {
                blocks.append(.section("Next time I see \(first)"))
                blocks.append(.list(points.map { p in
                    ExportItem(p.text, detail: p.lastMention.map { m in m.note(meeting: records.first { $0.id == m.callID }) })
                }, .check))
            }
        }
        blocks += personTasks(relation, stats: stats, isOwner: isOwner)

        // Meetings, newest first.
        if !list.rows.isEmpty {
            let shown = list.rows.prefix(Self.personMeetingRows)
            var columns = [ExportColumn("Date", weight: 1.3), ExportColumn("Title", weight: 4), ExportColumn("Minutes", trailing: true, weight: 1)]
            if !isOwner { columns.append(ExportColumn("Part", weight: 1)) }
            let rows = shown.map { row -> [ExportCell] in
                var cells: [ExportCell] = [.date(row.start), .text(row.title), Self.personMinutes(row.seconds)]
                if !isOwner { cells.append(.text(row.part == .spoke ? "Spoke" : "Invited")) }
                return cells
            }
            blocks += [.section("Meetings"), .table(ExportTable(columns: columns, rows: rows))]
            let earlier = list.rows.count - shown.count
            if earlier > 0 { blocks.append(.text("and \(earlier) earlier \(earlier == 1 ? "meeting" : "meetings")", .note)) }
        }

        let document = ExportDocument(eyebrow: "Person profile", title: name, blocks: blocks, footer: exportFooter(name))
        return ExportResult(name: ExportFileName.make(name, suffix: "Profile"), content: .document(document))
    }

    /// The relation as the page makes it: by the person's id, and by the name only when no other saved person has it.
    private func personRelation(name: String, id: String?, commitments: [Commitment]) -> PersonRelation {
        let same = savedPeople.filter { $0.isLive && $0.displayName == name }
        let withThem = records.filter { $0.speakerNames.values.contains(name) }
        let reviews = Dictionary(withThem.compactMap { r in paths.flatMap { CoachReview.load(in: $0.callDirectory(r.id)) }.map { (r.id, $0) } },
                                 uniquingKeysWith: { a, _ in a })
        return PersonRelation(name: name, personID: id, owner: owner, records: records, reviews: reviews, commitments: commitments,
                              nameIsUnique: same.count <= 1, now: now)
    }

    /// The first page's head: the name, "VP Finance · Finance · Northwind", the addresses, and the archetype when the
    /// page has one.
    private func personHero(_ s: PersonSubject, band: [ExportTile], extras: PersonExportExtras) -> ExportHero {
        let role = [s.person?.directory?.jobTitle, s.person?.directory?.department, s.person?.company].compactMap { $0?.nonBlank }
        var emails = s.person?.emails.filter { $0.state != .rejected && !$0.shared }.map(\.address) ?? []
        for e in s.voice?.emails ?? [] where !emails.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) { emails.append(e) }
        let archetype = extras.archetype?.nonBlank
        return ExportHero(name: s.name, subtitle: role.joined(separator: " · "), detail: emails.joined(separator: ", "),
                          monogram: Self.personInitials(s.name), label: archetype == nil ? nil : "How \(s.first) works", archetype: archetype,
                          line: extras.line, superpower: extras.superpower, kryptonite: extras.kryptonite, figures: band)
    }

    /// The band's four figures. A figure that is not known is left out, and a person never met has none.
    private func personBand(_ t: PersonMeetings.Together, isOwner: Bool, rows: [PersonMeetings.Row]) -> [ExportTile] {
        guard t.meetings > 0 else { return [] }
        var tiles: [ExportTile] = []
        let note = t.invitedOnly > 0 && !isOwner
            ? "spoke in \(rows.filter { $0.part == .spoke }.count), only invited to \(t.invitedOnly)" : nil
        let word = t.meetings == 1 ? "meeting" : "meetings"
        tiles.append(ExportTile("\(t.meetings)", !isOwner && t.met == t.meetings ? word + " together" : word, note: note))
        if let last = t.lastMet { tiles.append(ExportTile(shortDay(last), isOwner ? "last meeting" : "last met")) }
        if let c = t.cadence {
            tiles.append(ExportTile(c.word, "how often", note: "\(t.recent) in the last 90 days"))
        } else {
            tiles.append(ExportTile("\(t.recent)", t.recent == 1 ? "meeting in the last 90 days" : "meetings in the last 90 days"))
        }
        if t.seconds > 0 { tiles.append(ExportTile(Self.personLength(t.seconds), isOwner ? "in meetings" : "time together")) }
        return tiles
    }

    /// `cutIns`, `questions`: "You and Sam" shows that number, so the table does not show it again.
    private func personTalk(_ r: PersonRelation, stats: PersonStats, first: String, pulse: Bool, cutIns: Bool, questions: Bool) -> [ExportBlock] {
        var blocks: [ExportBlock] = [.section("How you two talk")]
        var together = "\(r.calls) \(r.calls == 1 ? "call" : "calls") together, \(Self.personLength(r.seconds))"
        if let gap = r.averageGapDays { together += String(format: ", about every %.0f days", gap) }
        blocks.append(.text(together, .body))
        func rate(_ v: Double?) -> ExportCell { v.map { .text(String(format: "%.1f", $0)) } ?? .empty }
        func pause(_ v: TimeInterval?) -> ExportCell { v.map { .text(String(format: "%.1f s", $0)) } ?? .empty }
        var rows: [[ExportCell]] = [[.text("Speaks first"), .text("\(r.ownerFirst)"), .text("\(r.theyFirst)")]]
        if !questions { rows.append([.text("Questions an hour"), rate(r.myQuestionsPerHour), rate(r.theirQuestionsPerHour)]) }
        if !cutIns { rows.append([.text("Cuts in an hour"), rate(r.iInterruptPerHour), rate(r.theyInterruptPerHour)]) }
        rows.append([.text("Usual reply"), pause(r.myReply), pause(r.theirReply)])
        rows = rows.filter { $0[1] != .empty || $0[2] != .empty }
        blocks.append(.table(ExportTable(columns: [ExportColumn("", weight: 2), ExportColumn("You", trailing: true), ExportColumn(first, trailing: true)],
                                         rows: rows)))
        let weeks = r.weekly.reduce(0) { $0 + $1.calls }
        // The Pulse shows the same weeks on the first page.
        if weeks > 0, !pulse {
            blocks.append(.charts([ExportChart(title: "Calls a week", caption: "\(weeks) \(weeks == 1 ? "call" : "calls") in the last 26 weeks",
                                               points: r.weekly.map { ExportPoint($0.start, Double($0.calls)) }, unit: "calls")]))
        }
        let byMeeting = Array(stats.meetings.filter { $0.talk > 0 }.prefix(8))
        if let longest = byMeeting.map(\.talk).max() {
            blocks += [.subsection("Talk time by meeting"),
                       .bars(byMeeting.map { ExportBar(personBarLabel($0.title, $0.start), value: Self.personLength($0.talk), fraction: $0.talk / longest) })]
        }
        let total = r.value.values.reduce(0, +)
        if total > 0 {
            let ratings: [(MeetingValue.Rating, String)] = [(.high, "High"), (.medium, "Medium"), (.low, "Low")]
            blocks += [.subsection("How it went"), .bars(ratings.map { k, word in
                let n = r.value[k] ?? 0
                return ExportBar(word, value: "\(n)", fraction: Double(n) / Double(total), strong: k == .high)
            })]
        }
        return blocks
    }

    /// The Tasks groups that the PDF keeps. What the owner promised the person and what the person owes are left out:
    /// they are often long and out of date, and the Tasks exports have them.
    private func personTasks(_ relation: PersonRelation?, stats: PersonStats, isOwner: Bool) -> [ExportBlock] {
        func item(_ i: PersonRelation.Item) -> ExportItem { ExportItem(i.task, detail: "\(i.title) · \(shortDay(i.date))") }
        var groups: [ExportBlock] = []
        if isOwner {
            if !stats.actionItems.isEmpty {
                groups += [.subsection("Your action items"),
                           .list(stats.actionItems.prefix(30).map { ExportItem($0.item.task, detail: "\($0.meetingTitle) · \(shortDay($0.start))") }, .bullet)]
            }
        } else if let r = relation, !r.myItems.isEmpty {
            // An action item has no state of its own: a plain row, never a box.
            groups += [.subsection("Yours from your 1:1s"), .list(r.myItems.map(item), .bullet)]
        }
        return groups.isEmpty ? [] : [.section("Tasks")] + groups
    }

    // MARK: CSV

    func exportPersonMeetings(_ item: String) -> ExportResult? {
        guard let s = personSubject(item) else { return nil }
        let list = PersonMeetings(records: records, name: s.name, isOwner: s.isOwner, people: filterPeople, now: now)
        guard !list.rows.isEmpty else { return nil }
        let columns = [ExportColumn("Date"), ExportColumn("Title"), ExportColumn("Minutes", trailing: true), ExportColumn("Platform"),
                       ExportColumn("Spoke or invited"), ExportColumn("Source"), ExportColumn("Tags")]
        let rows = list.rows.map { row -> [ExportCell] in
            [.dateTime(row.start), .text(row.title), Self.personMinutes(row.seconds), .text(row.platform.displayName),
             .text(row.part == .spoke ? "Spoke" : "Invited"), .text(row.notesOnly ? "Gemini notes" : "Recording"),
             row.tags.isEmpty ? .empty : .text(row.tags.joined(separator: "; "))]
        }
        return ExportResult(name: ExportFileName.make(s.name, suffix: "Meetings"), content: .table(ExportTable(columns: columns, rows: rows)))
    }

    /// The People list in its own first order (`PeopleSort.recent`, the owner first). The meetings and the last day
    /// are the list row's (`PersonStatistics`); the time together is the person page's band. Both are made once for
    /// all people.
    func exportPeople() -> ExportResult? {
        let stats = PersonStatistics.compute(records)
        let listed = PeopleSort.recent.order(profiles, stats: stats)
        guard !listed.isEmpty else { return nil }
        let together = PersonMeetings.secondsTogether(records: records, names: listed.map { ($0.name, $0.isOwner) }, people: filterPeople)
        let columns = [ExportColumn("Name"), ExportColumn("Job title"), ExportColumn("Department"), ExportColumn("Company"), ExportColumn("Addresses"),
                       ExportColumn("Meetings", trailing: true), ExportColumn("Last met"), ExportColumn("Time together (min)", trailing: true),
                       ExportColumn("Talk time (min)", trailing: true)]
        let rows = listed.map { v -> [ExportCell] in
            // Two saved people with one name: no one person's job or address is this row's.
            let shared = Self.sharedName(v.name, in: savedPeople)
            let p = shared ? nil : PeopleStore.id(forVoiceName: v.name, isOwner: v.isOwner, in: savedPeople).flatMap { saved.person($0.rawValue) }
            func text(_ s: String?) -> ExportCell { s?.nonBlank.map { .text($0) } ?? .empty }
            var emails = p?.emails.filter { $0.state != .rejected && !$0.shared }.map(\.address) ?? []
            for e in v.emails where !emails.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) { emails.append(e) }
            let s = stats[v.name]
            return [.text(v.name), text(p?.directory?.jobTitle), text(p?.directory?.department), text(p?.company), text(emails.joined(separator: "; ")),
                    .number(Double(s?.meetings.count ?? 0), decimals: 0), s?.lastHeard.map { .date($0) } ?? .empty,
                    together[v.name].map(Self.personMinutes) ?? .empty, s.map { Self.personMinutes($0.totalTalk) } ?? .empty]
        }
        let day = CSVWriter.field(.date(now), timeZone: .current)
        return ExportResult(name: ExportFileName.make("People \(day)"), content: .table(ExportTable(columns: columns, rows: rows)))
    }

    // MARK: Words

    /// A length as the person page says it: "59 min", "1 h 45 min", and "18 h" with no "0 min" after whole hours.
    private static func personLength(_ seconds: TimeInterval) -> String {
        let text = duration(seconds)
        return text.hasSuffix(" h 0 min") ? String(text.dropLast(" 0 min".count)) : text
    }

    private static func personMinutes(_ seconds: TimeInterval) -> ExportCell { .number((seconds / 60).rounded(), decimals: 0) }

    /// "Budget check-in, Jan 12, 2027" beside a bar. The day holds no place to break, so a label of two lines never
    /// ends with a year alone.
    private func personBarLabel(_ title: String, _ start: Date) -> String {
        "\(Self.personShort(title)), \(shortDay(start).replacingOccurrences(of: " ", with: "\u{A0}"))"
    }

    /// A title for a bar's label, which has room for about two lines with its day: cut at a word.
    private static func personShort(_ title: String, limit: Int = 32) -> String {
        guard title.count > limit else { return title }
        let head = title.prefix(limit)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }

    /// "SC" for Sam Carter; one letter for a name of one word.
    private static func personInitials(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first }.map { String($0).uppercased() }
        return letters.isEmpty ? nil : letters.joined()
    }

    private static func personSentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
