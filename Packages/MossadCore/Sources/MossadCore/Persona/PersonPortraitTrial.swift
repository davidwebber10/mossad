#if DEBUG
import Foundation

/// `Mossad --read-trial --portrait "<person>"` and `--read-trial --owner-portrait`: sends the portrait's request
/// for a person's saved read, or the request for the owner's dials, and prints the request's size, its cost, the
/// answer as the model gave it, and the portrait after the checks. It is how the portrait is judged on real reads
/// before a release. It only reads the profile: no portrait, no ledger, no usage row, and no log line is saved there.
public enum PersonPortraitTrial {
    static func wants(_ args: [String]) -> Bool { args.contains("--portrait") || args.contains("--owner-portrait") }

    static let usage = "Usage: Mossad --read-trial --portrait \"<person name or id>\" | --read-trial --portrait --people \"<a>,<b>\" | "
        + "--read-trial --portrait --all [--limit N] | --read-trial --owner-portrait [--model <id or alias>] [--estimate-only] [--profile <id>]"

    private static func rule(_ title: String) -> String {
        let line = String(repeating: "=", count: 72)
        return "\n\(line)\n\(title)\n\(line)"
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "(the answer could not be printed)"
    }

    struct Subject {
        var id: String
        var name: String
        var brief: PersonBrief
    }

    /// The people with a read that shows, as the run reads them: the most calls first.
    static func subjects(context c: PersonReadEvidence.Context, profile: CoachProfile) -> [Subject] {
        let others = c.saved.others.filter { !c.saved.notProfiled.contains($0.id) }
        let shared = Set(Dictionary(grouping: others, by: \.name).filter { $0.value.count > 1 }.keys)
        return others.filter { !shared.contains($0.name) }.compactMap { other in
            guard let brief = profile.note(on: other.name, people: c.saved)?.value.brief, brief.shows(ofOwner: false) else { return nil }
            return Subject(id: other.id, name: other.name, brief: brief)
        }.sorted { ($0.brief.calls, $1.id) > ($1.brief.calls, $0.id) }
    }

    /// One typed person: the subject, or the line that says why there is none.
    static func find(_ typed: String, among subjects: [Subject], context c: PersonReadEvidence.Context) -> (subject: Subject?, line: String?) {
        let saved = c.saved
        let matches = saved.knows(typed) ? [saved.canonical(typed)]
            : Array(Set(saved.others.filter { $0.name.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }.map { saved.canonical($0.id) }))
        guard matches.count == 1, let id = matches.first, let name = saved.name(of: id) else {
            return (nil, matches.isEmpty ? "\(typed): no saved person has that name or id." : "\(typed): two saved people have that name: give the id.")
        }
        guard let subject = subjects.first(where: { $0.id == id }) else { return (nil, "\(name): no read that shows is saved, so there is nothing to make a portrait from.") }
        return (subject, nil)
    }

    static func words(_ portrait: PersonaPortrait) -> [String] {
        var out: [String] = []
        for spec in PersonaDials.specs {
            let id = spec.dimension.rawValue
            guard let dial = portrait.dial(id) else { out.append("  \(id): not known"); continue }
            out.append("  \(id): \(dial.place.rawValue) (\(spec.left) | \(spec.right)), \(dial.moments.count) \(dial.moments.count == 1 ? "moment" : "moments")")
        }
        return out
    }

    /// `plan`, `makeModel`, `isLive`, and `usageFolder` are the read trial's own (`PersonReadTrial.command`).
    static func command(_ args: [String], paths: Paths, owner: String, plan: (name: String, service: UsageEvent.Service),
                        makeModel: (UsageLog) -> (any LanguageModel)?, isLive: @escaping @Sendable () -> Bool, usageFolder: URL,
                        now: @escaping @Sendable () -> Date, calendar: Calendar = .current, say: @escaping (String) -> Void) async -> Int32 {
        let ownerToo = args.contains("--owner-portrait")
        let all = args.contains("--all")
        let list = args.firstIndex(of: "--people").map { i in
            (args.indices.contains(i + 1) && !args[i + 1].hasPrefix("--") ? args[i + 1] : "").split(separator: ",").compactMap { String($0).trimmingCharacters(in: .whitespaces).nonBlank }
        }
        let typed = args.firstIndex(of: "--portrait").flatMap { args.indices.contains($0 + 1) && !args[$0 + 1].hasPrefix("--") ? args[$0 + 1] : nil }
        guard ownerToo || all || typed != nil || list?.isEmpty == false else {
            say(usage)
            return 1
        }
        let limit = args.firstIndex(of: "--limit").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }

        // The portrait reads no row of history: the talk numbers come from the records.
        let context = PersonReadEvidence.Context.load(paths: paths, owner: owner, facts: [])
        let profile = CoachProfile.peek(in: paths.coach)
        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: true)
        let known = subjects(context: context, profile: profile)
        var chosen: [Subject] = []
        if all {
            chosen = limit.map { Array(known.prefix(max(0, $0))) } ?? known
        } else {
            for one in list ?? typed.map({ [$0] }) ?? [] {
                let found = find(one, among: known, context: context)
                if let line = found.line { say(line) }
                if let s = found.subject, !chosen.contains(where: { $0.id == s.id }) { chosen.append(s) }
            }
        }
        let records = context.records.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let requests = chosen.map { s -> (subject: Subject, input: PersonPortraitWriter.Input, current: PersonaArchetype?, user: String) in
            let talk = ChatTools.talk(PersonRelation(name: s.name, personID: s.id, owner: owner, records: records, nameIsUnique: true, now: now(), calendar: calendar))
            let input = PersonPortraitWriter.input(person: s.id, name: s.name, brief: s.brief, context: context, talk: talk)
            let current = store.persona(of: s.id, saved: context.saved)?.archetype
            return (s, input, current, PersonPortraitWriter.user(input, current: current))
        }
        let pack = ownerToo ? OwnerPortraitWriter.pack(context: context) : nil
        if ownerToo, pack == nil { say("The owner speaks in no written call, so there is nothing to place the owner's dials from.") }
        guard !requests.isEmpty || pack != nil else {
            say("Nothing was sent.")
            return 1
        }

        let price = PersonReadBacklog.price(service: plan.service, model: plan.name)
        var estimate = requests.reduce(0.0) { $0 + PersonPortraitRun.cost(system: PersonPortraitWriter.system, user: $1.user, price: price.cost) }
        if let pack { estimate += PersonPortraitRun.cost(system: OwnerPortraitWriter.system, user: OwnerPortraitWriter.user(pack), price: price.cost) }
        say("Model \(plan.name). Portraits to write: \(requests.count)\(pack != nil ? ", and the owner's dials" : ""). One request each, one after the other.")
        say(plan.service == .local ? "The model is free." : price.known ? String(format: "Estimated cost: $%.2f.", estimate) : "The price of \(plan.name) is not known.")
        if args.contains("--estimate-only") {
            say("Nothing was sent.")
            return 0
        }

        try? FileManager.default.removeItem(at: usageFolder)
        defer { try? FileManager.default.removeItem(at: usageFolder) }
        let log = UsageLog(directory: usageFolder)
        guard let llm = makeModel(log) else {
            say("The AI provider in Settings > AI has no key. Nothing was sent.")
            return 1
        }
        var total = (requests: 0, dollars: 0.0), stopped = false
        /// What the requests since `before` cost: the owner paid for them, also when they gave nothing.
        func spent(since before: Int) -> String {
            let events = Array(log.all().dropFirst(before))
            let input = events.reduce(0) { $0 + ($1.inputTokens ?? 0) + ($1.cacheReadTokens ?? 0) + ($1.cacheWriteTokens ?? 0) }
            let output = events.reduce(0) { $0 + ($1.outputTokens ?? 0) }
            let dollars = events.reduce(0) { $0 + Pricing.cost($1) }
            total.requests += events.count
            total.dollars += dollars
            return events.isEmpty ? "Tokens: not known (the model kept no count). Cost: not known."
                                  : "Tokens: \(input) in, \(output) out. Cost: " + String(format: "$%.2f", dollars) + "."
        }
        func live() -> Bool {
            guard isLive() else { return false }
            say("")
            say("A call records now. The trial stopped before the next request, and nothing more was sent.")
            stopped = true
            return true
        }

        if let pack, !live() {
            say(rule("THE OWNER'S DIALS   \(pack.calls) calls in the pack, \(pack.left) older left out"))
            say("Request: \(OwnerPortraitWriter.system.count + OwnerPortraitWriter.user(pack).count) characters, \(pack.table.count) lines with an id.")
            let before = log.all().count
            do {
                let reply = try await OwnerPortraitWriter(llm: llm).ask(pack)
                say(spent(since: before))
                say("")
                say("THE ANSWER")
                say(json(reply))
                let made = OwnerPortraitWriter.checked(reply, pack: pack, calls: pack.calls + pack.left, now: now())
                say("")
                say("AFTER THE CHECKS")
                for line in words(made.portrait) { say(line) }
                say("\(made.dropped) \(made.dropped == 1 ? "dial" : "dials") dropped: not lines of the owner from 2 calls.")
            } catch {
                say("No answer: \(error)")
                say(spent(since: before))
            }
        }
        for request in requests where !stopped {
            if live() { break }
            let s = request.subject
            say(rule("\(s.name.uppercased())   a read from \(s.brief.calls) calls, \(request.input.points.count) points"))
            say("Request: \(PersonPortraitWriter.system.count + request.user.count) characters.")
            if let current = request.current, !current.isEmpty { say("The archetype of now: \(current.name)\(current.fromRead ? "" : " (from the counted habits)").") }
            let before = log.all().count
            do {
                let sameRead = store.persona(of: s.id, saved: context.saved)?.portrait.map { PersonPortraitDue.sameRead($0.readUpdated, s.brief.updated) } ?? false
                let result = try await PersonPortraitWriter(llm: llm).write(request.input, current: request.current, sameRead: sameRead, now: now())
                say(spent(since: before))
                for (n, answer) in result.answers.enumerated() {
                    say("")
                    say(result.answers.count > 1 ? "THE ANSWER \(n + 1) OF \(result.answers.count)" : "THE ANSWER")
                    say(json(answer))
                }
                let made = result.made
                say("")
                say("AFTER THE CHECKS")
                if !made.refused.isEmpty {
                    say("The archetype was refused (\(made.refused.joined(separator: ", "))): none is saved from this read.")
                } else if let a = made.archetype {
                    say("\(a.name)   [\(a.symbol)]")
                    say(a.line)
                    say("Superpower: \(a.superpower)   (\(made.portrait.superpowerMoments.count) moments)")
                    say("Kryptonite: \(a.kryptonite)   (\(made.portrait.kryptoniteMoments.count) moments)")
                }
                say("Chips: " + (made.portrait.chips.isEmpty ? "none" : made.portrait.chips.map { "\($0.words) (\($0.moments.count))" }.joined(separator: " | ")))
                say("Dials:")
                for line in words(made.portrait) { say(line) }
                say("\(made.dropped) with no point of the read, \(made.droppedChips) \(made.droppedChips == 1 ? "chip" : "chips") out by the word check. Requests: \(made.requests).")
            } catch {
                say("No answer: \(error)")
                say(spent(since: before))
            }
        }
        say(rule("TOTAL: \(total.requests) \(total.requests == 1 ? "request" : "requests"), " + String(format: "$%.2f", total.dollars)))
        say("Nothing was saved.")
        return stopped ? 3 : 0
    }
}
#endif
