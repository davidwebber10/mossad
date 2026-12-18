#if DEBUG
import Foundation

/// `Mossad --read-trial`: writes the read of one person, or of each person over the bar, from the profile's own
/// calls and prints it with the dropped points and their reasons. It is how the read is judged on real calls before
/// a release. It only reads the profile: no read, no ledger, no usage row, and no log line is saved there.
public enum PersonReadTrial {
    // MARK: Is a call live

    /// The last "Call started" or "Call ended" line of the log: true while a call records. Nil with neither.
    static func callInLog(_ log: String) -> Bool? {
        for line in log.split(separator: "\n").reversed() {
            if line.contains(" Call started") { return true }
            if line.contains(" Call ended") { return false }
        }
        return nil
    }

    /// The app in front says so in `foreground.json` (a file that does not read is a call, as for a worker); with
    /// no such file, the log's last line about a call says so.
    static func callIsLive(foreground: ForegroundState.Read, log: String?) -> Bool {
        switch foreground {
        case .state(let state): state.recording && ProcessFacts.startTime(of: state.pid) != nil
        case .unreadable: true
        case .missing: log.flatMap(callInLog) ?? false
        }
    }

    /// The check of a command, which has no app around it. It reads two files and writes none.
    public static func callIsLive(paths: Paths, home: URL, environment: [String: String]) -> Bool {
        let file = paths.logs.appendingPathComponent("mossad.log")
        var tail: String?
        if let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: size > 2_000_000 ? size - 2_000_000 : 0)
            tail = (try? handle.readToEnd()).map { String(decoding: $0, as: UTF8.self) }
        }
        return callIsLive(foreground: ForegroundState.read(ForegroundState.url(home: home, environment: environment)), log: tail)
    }

    // MARK: One person

    struct Numbers {
        var requests = 0
        var inputTokens = 0
        var outputTokens = 0
        var dollars = 0.0
        var people = 0
    }

    private static func rule(_ title: String) -> String {
        let line = String(repeating: "=", count: 72)
        return "\n\(line)\n\(title)\n\(line)"
    }

    /// A read as the page shows it: the headline, then each section with its points.
    static func plain(_ brief: PersonBrief) -> [String] {
        var out = [brief.headline]
        for s in brief.sections {
            out.append("")
            out.append(s.title)
            out += s.points.map { "- " + $0.text }
        }
        return out
    }

    /// The day and the person's own words of a moment, from the record.
    static func proof(_ pointer: PersonaPointer, person: String, context c: PersonReadEvidence.Context) -> String? {
        guard let r = c.records[pointer.callID], let u = pointer.utterance(in: r, person: person, saved: c.saved) else { return nil }
        let words = u.text.count > 320 ? String(u.text.prefix(320)) + " ..." : u.text
        return "\(PersonReadEvidence.dayText(PersonReadEvidence.Context.day(r.start)))  \"\(words)\""
    }

    static func report(_ result: PersonReadResult, evidence e: PersonReadEvidence, context c: PersonReadEvidence.Context) -> [String] {
        var out = ["", "THE NEW READ"]
        func proofs(_ p: PersonBrief.Point, insight: PersonBrief.Point? = nil) -> [String] {
            var lines: [String] = []
            if let say = p.say { lines.append("    Try: \(say)") }
            // The proof of an advice point is its insight's, which is printed with the insight.
            if let insight { lines.append("    Rests on: \(insight.text)"); return lines }
            if let calls = p.calls { lines.append("    Seen in \(calls) of \(e.bar.calls) calls.") }
            lines += (p.moments ?? []).prefix(3).compactMap { proof($0, person: e.person, context: c) }.map { "      " + $0 }
            return lines
        }
        if let brief = result.brief {
            var top = PersonBrief.Point(text: brief.headline, moments: brief.headlineMoments ?? [])
            top.calls = result.kept.first { PersonReadRules.named($0.text, first: e.first) == brief.headline }
                .flatMap { PersonReadRules.moments(of: $0, in: PersonReadDraft(points: result.kept), table: e.table) }.map { Set($0.map(\.call.id)).count }
            if brief.headline.nonBlank != nil {
                out.append(brief.headline)
                out += proofs(top)
            } else {
                out.append("(no headline)")
            }
            let all = [top] + brief.sections.flatMap(\.points)
            for s in brief.sections {
                out.append("")
                out.append(s.title)
                for p in s.points {
                    out.append("- " + p.text)
                    out += proofs(p, insight: p.restsOn.flatMap { id in all.first { $0.id == id } })
                }
            }
        } else {
            out.append("No read: the answer has no point to show. Nothing would be saved, and the person would be asked again after 3 more calls.")
        }
        out += ["", "DROPPED"]
        if result.dropped.isEmpty { out.append("Nothing was dropped.") }
        for d in result.dropped {
            out.append("- [\(d.point.id)] " + PersonReadRules.named(d.point.text, first: e.first))
            if let say = d.point.say { out.append("    Try: " + PersonReadRules.named(say, first: e.first)) }
            out.append("    code: " + d.reason.words + (d.detail.map { " (\"\($0)\")" } ?? ""))
            // What it cited, so the reader can say whether the drop was right.
            if d.point.section?.isAdvice != true, let cited = PersonReadRules.moments(of: d.point, in: result.draft, table: e.table) {
                out += PersonReadRules.pointers(cited).prefix(3).compactMap { proof($0, person: e.person, context: c) }.map { "      " + $0 }
            }
        }
        if result.removedIDs > 0 {
            out.append("\(result.removedIDs) cited \(result.removedIDs == 1 ? "id was" : "ids were") no line of this person in the pack, and came off \(result.removedIDs == 1 ? "its point" : "their points").")
        }
        return out
    }

    /// One person: the header, the read of now, the new read, the dropped points, and the sizes. One request.
    static func person(_ id: String, context c: PersonReadEvidence.Context, profile: CoachProfile, llm: any LanguageModel, usage: UsageLog, now: Date,
                       numbers: inout Numbers) async -> [String] {
        guard let all = PersonReadEvidence.build(person: id, context: c, profile: profile) else { return [] }
        var out = [rule("\(all.name.uppercased())   \(all.bar.calls) calls on \(all.bar.days) days, \(Int(all.bar.talkSeconds / 60)) minutes of talk")]
        out += ["", "THE READ OF NOW"]
        if let saved = profile.note(on: all.name, people: c.saved)?.value.brief, saved.headline.nonBlank != nil || !saved.sections.isEmpty {
            out.append("(style \(saved.style ?? 1), from \(saved.calls) calls)")
            out += plain(saved)
        } else {
            out.append("No read is saved.")
        }
        let before = usage.all().count
        numbers.people += 1
        // What the person's requests cost, also when they gave no read: the owner paid for them.
        func spent() -> (requests: Int, line: String) {
            let events = Array(usage.all().dropFirst(before))
            let input = events.reduce(0) { $0 + ($1.inputTokens ?? 0) + ($1.cacheReadTokens ?? 0) + ($1.cacheWriteTokens ?? 0) }
            let output = events.reduce(0) { $0 + ($1.outputTokens ?? 0) }
            let dollars = events.reduce(0) { $0 + Pricing.cost($1) }
            numbers.inputTokens += input
            numbers.outputTokens += output
            numbers.dollars += dollars
            return (events.count, events.isEmpty ? "Tokens: not known (the model kept no count). Cost: not known."
                                                 : "Tokens: \(input) in, \(output) out. Cost: " + String(format: "$%.2f", dollars) + ".")
        }
        do {
            let result = try await PersonReadWriter(llm: llm).read(all, now: now)
            // The pack as it was sent: an id of a call that the budget left out is no line of it.
            let e = result.leftCalls > all.left ? all.fitted(to: result.packCharacters) : all
            out += report(result, evidence: e, context: c)
            numbers.requests += result.requests
            out += ["", "SIZES"]
            out.append("Pack: \(result.packCalls) of \(result.packCalls + result.leftCalls) calls with lines of this person fit (\(result.leftCalls) older left out), "
                + "\(result.packCharacters) characters of conversations, \(e.table.count) lines with an id. Habits in the index: \(e.habits.count).")
            out.append("Characters: \(result.writerCharacters) to the writer. Requests: \(result.requests).")
            out.append(spent().line)
        } catch {
            let cost = spent()
            numbers.requests += cost.requests
            out += ["", "THE NEW READ", "No read: \(error)", "Requests: \(cost.requests). " + cost.line]
        }
        return out
    }

    // MARK: The command

    /// The model of a trial: `--model <id or alias>`, else the People model (`ModelJob.people`), so the trial reads
    /// as the app would.
    public static func model(_ args: [String], people: String) -> String {
        if let flag = args.firstIndex(of: "--model"), args.indices.contains(flag + 1), !args[flag + 1].hasPrefix("--") { return args[flag + 1] }
        return people
    }

    static let usage = "Usage: Mossad --read-trial \"<person name or id>\" | --read-trial --people \"<a>,<b>\" | --read-trial --all [--limit N] "
        + "[--model <id or alias>] [--estimate-only] [--profile <id>]\n" + PersonPortraitTrial.usage

    /// One typed person: the id, or the line that says why there is none.
    static func find(_ typed: String, context: PersonReadEvidence.Context) -> (id: String?, line: String?) {
        let saved = context.saved
        let matches = saved.knows(typed) ? [saved.canonical(typed)]
            : Array(Set(saved.others.filter { $0.name.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }.map { saved.canonical($0.id) }))
        guard matches.count == 1, let id = matches.first, let name = saved.name(of: id) else {
            return (nil, matches.isEmpty ? "\(typed): no saved person has that name or id." : "\(typed): two saved people have that name: give the id.")
        }
        let first = PersonNames.first(name)
        if let line = context.bar(of: id).line(first: first) { return (nil, "\(name): \(line)") }
        return (id, nil)
    }

    /// `--read-trial "<person name or id>"`, `--read-trial --people "<a>,<b>"`, or `--read-trial --all [--limit N]`;
    /// `--estimate-only` sends nothing. `plan` names the trial's model with no key (`model(_:provider:chosen:)`);
    /// `makeModel` makes it with a usage log in `usageFolder`, a folder outside the profile that is removed at the
    /// end. `isLive` is asked before each person. A key is never printed.
    public static func command(_ args: [String], paths: Paths, owner: String, plan: (name: String, service: UsageEvent.Service)?,
                               makeModel: (UsageLog) -> (any LanguageModel)?, isLive: @escaping @Sendable () -> Bool, usageFolder: URL,
                               now: @escaping @Sendable () -> Date = Date.init, say: @escaping (String) -> Void) async -> Int32 {
        guard let plan else {
            say("The AI provider in Settings > AI has no model for the read. Nothing was sent.")
            return 1
        }
        guard let flag = args.firstIndex(of: "--read-trial") else { return 1 }
        // The portrait's trial reads the saved read and writes none.
        if PersonPortraitTrial.wants(args) {
            return await PersonPortraitTrial.command(args, paths: paths, owner: owner, plan: plan, makeModel: makeModel, isLive: isLive, usageFolder: usageFolder, now: now, say: say)
        }
        let all = args.contains("--all")
        let list = args.firstIndex(of: "--people").map { i in
            (args.indices.contains(i + 1) && !args[i + 1].hasPrefix("--") ? args[i + 1] : "").split(separator: ",").compactMap { String($0).trimmingCharacters(in: .whitespaces).nonBlank }
        }
        let typed = args.indices.contains(flag + 1) && !args[flag + 1].hasPrefix("--") ? args[flag + 1] : nil
        guard all || typed != nil || list?.isEmpty == false else {
            say(usage)
            return 1
        }
        let limit = args.firstIndex(of: "--limit").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }

        let context = PersonReadEvidence.Context.load(paths: paths, owner: owner)
        let profile = CoachProfile.peek(in: paths.coach)
        let saved = context.saved
        var chosen: [String] = []
        var under: [(name: String, bar: PersonReadBar)] = []
        var over = 0
        if all {
            let people = context.people.compactMap { id in saved.name(of: id).map { (id: id, name: $0, bar: context.bar(of: id)) } }
                .sorted { ($0.bar.calls, $1.name) > ($1.bar.calls, $0.name) }
            chosen = people.filter(\.bar.isMet).map(\.id)
            under = people.filter { !$0.bar.isMet }.map { ($0.name, $0.bar) }
            over = chosen.count
            if let limit { chosen = Array(chosen.prefix(max(0, limit))) }
        } else {
            // The people in the order they were typed. One who is not found or is under the bar is one line.
            for one in list ?? typed.map { [$0] } ?? [] {
                let found = find(one, context: context)
                if let line = found.line { say(line) }
                if let id = found.id, !chosen.contains(id) { chosen.append(id) }
            }
            guard !chosen.isEmpty else {
                say("Nothing was sent.")
                return 1
            }
        }

        let candidates = chosen.compactMap { id in saved.name(of: id).map { PersonReadBacklog.Candidate(person: id, name: $0, bar: context.bar(of: id), due: .first) } }
        let estimate = PersonReadBacklog.estimate(candidates: candidates, context: context, profile: profile, model: plan.name, service: plan.service, now: now())
        say("Model \(plan.name). People to read: \(chosen.count). One request for a person, one after the other.")
        say(estimate.free ? "The model is free." : estimate.priceKnown
            ? String(format: "Estimated cost: $%.2f (about %d input and %d output tokens).", estimate.dollars, estimate.inputTokens, estimate.outputTokens)
            : "The price of \(plan.name) is not known.")
        if args.contains("--estimate-only") || chosen.isEmpty {
            for u in under { say("\(u.name): \(u.bar.line(first: PersonNames.first(u.name)) ?? "")") }
            say("Nothing was sent.")
            return 0
        }

        try? FileManager.default.removeItem(at: usageFolder)
        defer { try? FileManager.default.removeItem(at: usageFolder) }
        let usage = UsageLog(directory: usageFolder)
        guard let llm = makeModel(usage) else {
            say("The AI provider in Settings > AI has no key. Nothing was sent.")
            return 1
        }
        var numbers = Numbers(), stopped = false
        for id in chosen {
            if isLive() {
                say("")
                say("A call records now. The trial stopped before the next person, and nothing more was sent.")
                stopped = true
                break
            }
            for line in await person(id, context: context, profile: profile, llm: llm, usage: usage, now: now(), numbers: &numbers) { say(line) }
        }
        if !under.isEmpty {
            say(rule("UNDER THE BAR: NO REQUEST"))
            for u in under { say("\(u.name): \(u.bar.line(first: PersonNames.first(u.name)) ?? "")") }
        }
        say(rule("TOTAL: \(numbers.people) \(numbers.people == 1 ? "person" : "people"), \(numbers.requests) \(numbers.requests == 1 ? "request" : "requests"), \(numbers.inputTokens) tokens in, "
            + "\(numbers.outputTokens) tokens out, " + String(format: "$%.2f", numbers.dollars)))
        if all { say("\(under.count) \(under.count == 1 ? "person" : "people") under the bar. \(max(0, over - numbers.people)) over the bar not read.") }
        say("Nothing was saved.")
        return stopped ? 3 : 0
    }
}
#endif
