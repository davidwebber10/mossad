import Foundation

/// The Analytics page as a file, by the page's own rules: `AnalyticsReport`, `AnalyticsFindings`, and
/// `CommunicationTrends` over `MeetingFacts`.
extension ChatTools {
    /// The page's period: the one asked for, else the page's default, the last 30 days.
    private func analyticsPeriod(_ period: DateInterval?) -> DateInterval {
        period ?? AnalyticsRange.last30Days.interval(now: now, earliest: records.map(\.start).min())
    }

    private func analyticsReport(_ interval: DateInterval) -> AnalyticsReport {
        let usage = paths.map { UsageLog(directory: $0.usage).all() } ?? []
        let reviews = Dictionary(uniqueKeysWithValues: records.filter { interval.contains($0.start) }.compactMap { r in
            paths.flatMap { CoachReview.load(in: $0.callDirectory(r.id)) }.map { (r.id, $0) }
        })
        let commitments = paths.flatMap { CommitmentBook.peek(in: $0.commitments) }?.visible ?? []
        return AnalyticsReport(records: records, usage: usage, owner: owner, interval: interval, reviews: reviews, commitments: commitments)
    }

    /// "2026-11-17 to 2026-12-17": the last day is the one before the period's end.
    private func analyticsSpan(_ i: DateInterval) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return "\(f.string(from: i.start)) to \(f.string(from: max(i.start, i.end.addingTimeInterval(-1))))"
    }

    func exportAnalyticsReport(_ period: DateInterval?) -> ExportResult? {
        let interval = analyticsPeriod(period)
        let r = analyticsReport(interval)
        guard r.calls > 0 else { return nil }
        let title = "\(shortDay(interval.start)) to \(shortDay(max(interval.start, interval.end.addingTimeInterval(-1))))"
        let trends = CommunicationTrends(facts: MeetingFactsCache().facts(for: records, owner: owner), interval: interval)
        let blocks = yourTime(r) + yourWeek(r) + topics(r) + meetWith(r) + communicate(r, trends) + outcomes(r) + costs(r)
        let document = ExportDocument(eyebrow: "Analytics", title: title, tiles: headline(r), blocks: blocks, footer: exportFooter("Analytics, \(title)"))
        return ExportResult(name: ExportFileName.clean("Analytics " + analyticsSpan(interval)), content: .document(document))
    }

    // MARK: The groups, in the page's order

    private func headline(_ r: AnalyticsReport) -> [ExportTile] {
        // Whole days, as the page counts them, so the tile and the finding give the same weekly time.
        let weeks = max(1, (r.interval.duration / 86_400).rounded() / 7)
        let c = r.communication
        let shares = [c.oneOnOneShare.map { "1:1 \(Self.percent($0))" }, c.groupShare.map { "groups \(Self.percent($0))" }].compactMap { $0 }
        var tiles = [
            ExportTile(Self.hours(r.callSeconds), "Time in calls", note: "\(Self.hours(r.callSeconds / weeks)) a week"),
            ExportTile("\(r.calls)", "Calls", note: "\(Int((Double(r.calls) / weeks).rounded())) a week"),
            ExportTile(Self.percent(Double(r.scheduled.calls) / Double(r.calls)), "Scheduled",
                       note: "\(Self.percent(r.scheduled.seconds / max(r.callSeconds, 1))) of call time"),
        ]
        // A share that is not known is left out, never shown as a dash.
        if let share = r.talkShare { tiles.append(ExportTile(Self.percent(share), "Your talk share", note: shares.isEmpty ? nil : shares.joined(separator: " · "))) }
        return tiles
    }

    private func yourTime(_ r: AnalyticsReport) -> [ExportBlock] {
        var blocks: [ExportBlock] = [.section("Your time"), .text(AnalyticsFindings.time(r), .lead)]
        if let finding = AnalyticsFindings.scheduled(r) { blocks.append(.text(finding, .body)) }
        blocks.append(.facts([ExportFact("Calls", "\(r.scheduled.calls) scheduled of \(r.calls)"),
                              ExportFact("Time", "\(Self.hours(r.scheduled.seconds)) of \(Self.hours(r.callSeconds))")]))
        func average(_ s: AnalyticsReport.Slice) -> String? { s.calls > 0 ? Self.hours(s.seconds / Double(s.calls)) : nil }
        switch (average(r.scheduled), average(r.unscheduled)) {
        case let (a?, b?): blocks.append(.text("Scheduled calls average \(a); unscheduled \(b).", .secondary))
        case let (a?, nil): blocks.append(.text("Scheduled calls average \(a).", .secondary))
        case let (nil, b?): blocks.append(.text("Unscheduled calls average \(b).", .secondary))
        case (nil, nil): break
        }
        return blocks
    }

    private func yourWeek(_ r: AnalyticsReport) -> [ExportBlock] {
        let w = r.workday
        var blocks: [ExportBlock] = [.section("Your week"), .text(AnalyticsFindings.busiestHours(r.heat) ?? "No calls at a regular time yet", .lead)]
        guard w.workdays > 0 else { return blocks }
        if let finding = AnalyticsFindings.workdays(w) { blocks.append(.text(finding, .body)) }
        var facts = [ExportFact("In calls per work day", Self.hours(w.hoursPerWorkday * 3600)), ExportFact("Of 8 to 6 in calls", Self.percent(w.coreHoursShare))]
        if let b = w.backToBackShare { facts.append(ExportFact("Calls back to back", Self.percent(b))) }
        facts.append(ExportFact("Work days with no calls", "\(w.callFreeDays) of \(w.workdays)"))
        return blocks + [.facts(facts)]
    }

    private func topics(_ r: AnalyticsReport) -> [ExportBlock] {
        var blocks: [ExportBlock] = []
        if let finding = AnalyticsFindings.topics(r) {
            let top = Array(r.tags.prefix(10)), peak = max(top.first?.seconds ?? 1, 1)
            blocks += [.text(finding, .lead), .bars(top.map { ExportBar($0.name, value: Self.hours($0.seconds), fraction: $0.seconds / peak) })]
        }
        if let finding = AnalyticsFindings.value(r) {
            let total = max(r.valueSeconds.values.reduce(0, +), 1)
            let ratings: [(MeetingValue.Rating, String)] = [(.high, "High"), (.medium, "Medium"), (.low, "Low")]
            blocks += [.text(finding, blocks.isEmpty ? .lead : .body),
                       .bars(ratings.map { let share = (r.valueSeconds[$0.0] ?? 0) / total; return ExportBar($0.1, value: Self.percent(share), fraction: share) })]
            if !r.lowValueRepeats.isEmpty {
                blocks += [.subsection("Rated low more than once"), .list(r.lowValueRepeats.prefix(4).map { ExportItem($0.name, trailing: "\($0.calls)×") }, .bullet)]
            }
            blocks.append(.text("The coach rates each meeting's worth when it reviews the call.", .note))
        }
        return blocks.isEmpty ? [] : [.section("What you meet about")] + blocks
    }

    private func meetWith(_ r: AnalyticsReport) -> [ExportBlock] {
        guard !r.people.isEmpty else { return [] }
        let rows: [[ExportCell]] = r.people.prefix(8).map { p in
            let together = p.mySpeech + p.theirSpeech
            return [.text(p.name), .number(Double(p.calls), decimals: 0), .text(Self.hours(p.seconds)), .text(Self.percent(p.seconds / max(r.callSeconds, 1))),
                    together > 0 ? .text("You \(Self.percent(p.mySpeech / together))") : .empty, p.lastMet.map { .date($0) } ?? .empty]
        }
        let table = ExportTable(columns: [ExportColumn("Name", weight: 2.2), ExportColumn("Calls", trailing: true), ExportColumn("Time", trailing: true),
                                          ExportColumn("Share of time", trailing: true), ExportColumn("Talk balance", trailing: true),
                                          ExportColumn("Last met", trailing: true, weight: 1.3)], rows: rows)
        var blocks: [ExportBlock] = [.section("Who you meet with")]
        if let finding = AnalyticsFindings.people(r) { blocks.append(.text(finding, .lead)) }
        return blocks + [.table(table)]
    }

    private func communicate(_ r: AnalyticsReport, _ trends: CommunicationTrends) -> [ExportBlock] {
        let charts = trends.series(.all).filter { !$0.points.isEmpty }.map(Self.trendChart)
        let finding = AnalyticsFindings.communication(r.communication, talkShare: r.talkShare)
        guard finding != nil || !charts.isEmpty else { return [] }
        var blocks: [ExportBlock] = [.section("How you communicate")]
        if let finding { blocks.append(.text(finding, .lead)) }
        if !charts.isEmpty { blocks.append(.charts(charts)) }
        return blocks
    }

    /// One chart of "How you communicate". A share is drawn in percent. A chart of all meetings that follows the
    /// size has a line per size on the page; a chart here has one line, so it gives each size's typical value in
    /// words and no line of all sizes, which would move with the mix of meetings.
    private static func trendChart(_ s: CommunicationTrends.Series) -> ExportChart {
        typealias T = CommunicationTrends
        let scale = s.metric == .talkShare ? 100.0 : 1
        var caption = s.sentence
        if let usual = s.usualText { caption += ". \(usual)" }
        if let typical = s.typical {
            caption += ". Typical meeting \(T.text(s.metric, typical))"
        } else {
            let each = s.parts.compactMap { p in p.typical.map { "typical \(p.split == .oneOnOne ? "1:1" : "group") \(T.text(s.metric, $0))" } }
            let said = each.joined(separator: ", ")
            if !said.isEmpty { caption += ". " + said.prefix(1).uppercased() + said.dropFirst() }
        }
        return ExportChart(title: T.title(s.metric), caption: caption,
                           points: s.points.sorted { $0.date < $1.date }.map { ExportPoint($0.date, $0.value * scale) },
                           line: s.line.map { ExportPoint($0.date, $0.value * scale) },
                           band: s.usual.map { ($0.low * scale)...($0.high * scale) },
                           unit: s.metric == .talkShare ? "%" : T.unit(s.metric))
    }

    private func outcomes(_ r: AnalyticsReport) -> [ExportBlock] {
        let o = r.outcomes
        var blocks: [ExportBlock] = [.section("Outcomes")]
        if let finding = AnalyticsFindings.outcomes(o) { blocks.append(.text(finding, .lead)) }
        var facts = [ExportFact("Action items an hour", String(format: "%.1f", o.itemsPerHour)), ExportFact("Decisions an hour", String(format: "%.1f", o.decisionsPerHour))]
        if let share = o.withOutcomesShare { facts.append(ExportFact("Calls with an item or a decision", Self.percent(share))) }
        facts.append(ExportFact("Items yours · others’", "\(o.mine) · \(o.others)"))
        if o.commitmentsMade > 0 { facts.append(ExportFact("Your tasks done", "\(o.commitmentsDone) of \(o.commitmentsMade)")) }
        return blocks + [.facts(facts)]
    }

    private func costs(_ r: AnalyticsReport) -> [ExportBlock] {
        let c = r.cost
        guard c.total > 0 else { return [] }
        let days = max(1, r.interval.duration / 86_400)
        let services: [(UsageEvent.Service, String)] = [(.claude, "Claude"), (.openai, "OpenAI"), (.openrouter, "OpenRouter"), (.assemblyai, "AssemblyAI"),
                                                        (.deepgram, "Deepgram"), (.elevenlabs, "ElevenLabs")]
        let purposes: [(UsageEvent.Purpose, String)] = [(.transcription, "Transcription"), (.live, "Live transcript"), (.summary, "Summaries"),
                                                        (.coach, "Coach reviews"), (.weeklyEmail, "Weekly email"), (.question, "Questions"),
                                                        (.persona, "How people think")]
        var blocks: [ExportBlock] = [.section("Costs"), .text("\(Self.money(c.total)) this period, \(Self.money(c.perCall)) a call", .lead),
                                     .text("About \(Self.money(c.total / days * 30)) a month at this rate", .secondary)]
        blocks.append(.facts([ExportFact("Per call", Self.money(c.perCall)), ExportFact("Per hour of calls", Self.money(c.perCallHour))]
                             + services.compactMap { s in c.byService[s.0].flatMap { $0 > 0 ? ExportFact(s.1, Self.money($0)) : nil } }))
        let byPurpose = purposes.compactMap { p in c.byPurpose[p.0].flatMap { $0 > 0 ? ExportFact(p.1, Self.money($0)) : nil } }
        if !byPurpose.isEmpty { blocks.append(.facts(byPurpose)) }
        if c.estimatedShare > 0.01 {
            blocks.append(.text("\(Self.percent(c.estimatedShare)) is estimated from call length and transcript size, for calls from before usage was logged.", .note))
        }
        return blocks
    }

    private static func hours(_ seconds: TimeInterval) -> String { AnalyticsFindings.duration(seconds) }

    private static func money(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(dollars < 10 ? 2 : 0)))
    }

    // MARK: The meetings

    /// One row per meeting of the period, as the report counts them, oldest first, with the numbers of `MeetingFacts`.
    func exportAnalyticsMeetings(_ period: DateInterval?) -> ExportResult? {
        let interval = analyticsPeriod(period)
        let meetings = analyticsReport(interval).records
        guard !meetings.isEmpty else { return nil }
        let facts = Dictionary(MeetingFactsCache().facts(for: meetings, owner: owner).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func number(_ v: Double?, _ decimals: Int = 1, scale: Double = 1) -> ExportCell {
            guard let v, v.isFinite else { return .empty }
            let p = pow(10, Double(decimals))
            return .number((v * scale * p).rounded() / p, decimals: decimals)
        }
        let columns = ["Date", "Title", "Minutes", "People", "Names", "Platform", "Kind", "Tags", "Your talk share %", "Questions an hour",
                       "Cut-ins an hour", "Cut off an hour", "Pace (words a minute)", "Fillers a minute", "Average turn (s)", "Longest turn (s)",
                       "Reply time (s)", "Decisions", "Action items", "Screens", "Silence %", "Meeting pace (words a minute)", "Coach rating (1 to 3)"]
            .map { ExportColumn($0) }
        let rows: [[ExportCell]] = meetings.map { r in
            let f = facts[r.id], mine = f?.owner?.values ?? [:], v = f?.values ?? [:]
            let minutes = v[.length].map { $0 / 60 } ?? max(0, r.end.timeIntervalSince(r.start)) / 60
            let names = f?.people.filter(\.isMain).map(\.name) ?? []
            return [.dateTime(r.start), .text(r.title), number(minutes, 0), number(f.map { Double($0.mainVoices) }, 0),
                    names.isEmpty ? .empty : .text(names.joined(separator: ", ")), .text(r.platform.displayName), r.kind.map { .text($0) } ?? .empty,
                    r.tags.isEmpty ? .empty : .text(r.tags.joined(separator: ", ")), number(mine[.talkShare], scale: 100), number(mine[.questionsPerHour]),
                    number(mine[.cutInsPerHour]), number(mine[.cutOffsPerHour]), number(mine[.wordsPerMinute], 0), number(mine[.fillersPerMinute]),
                    number(mine[.averageTurn]), number(mine[.longestTurn]), number(mine[.responseGap]), number(v[.decisions], 0),
                    number(v[.actionItems], 0), number(v[.screens], 0), number(v[.silenceShare], scale: 100), number(v[.wordsPerMinute], 0),
                    number(v[.value], 0)]
        }
        return ExportResult(name: ExportFileName.clean("Meetings " + analyticsSpan(interval)), content: .table(ExportTable(columns: columns, rows: rows)))
    }
}
