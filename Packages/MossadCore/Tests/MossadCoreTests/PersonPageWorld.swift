import XCTest
@testable import MossadCore

/// A made-up Mac for the person page, as real records and files in a temp folder: the owner Avery Webb; Sam Carter
/// with every part; Ana Ruiz with three calls and a read in the older style; Lou Park over the bar with no read
/// yet; Dana Lee, who keeps no read; two people named Lee Park; and an older record of Sam that Sam took in.
struct PersonPageWorld {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }

    static let owner = "Avery Webb"
    static let neutral = "We went through the shipping lanes and the carrier schedule for the next quarter in some detail today"
    /// The weeks of Sam's meetings, oldest first: two of them have none.
    static let weeks = [1, 1, 2, 1, 0, 1, 1, 2, 1, 1, 1, 2, 1, 1, 0, 1, 1, 3, 1, 1, 2, 1, 1, 2, 1, 2]

    let paths: Paths
    var people: [Person]
    var records: [CallRecord]

    // MARK: People

    static func person(_ id: String, _ name: String, email: String? = nil, owner: Bool = false, off: Bool = false) -> Person {
        var p = Person(id: PersonID(rawValue: id), displayName: name, isOwner: owner, origin: owner ? .owner : .migration, at: now)
        if let email { p.emails = [EmailIdentity(address: email, state: .verified, source: .owner, at: now)] }
        p.doNotProfile = off
        return p
    }

    static var madeUpPeople: [Person] {
        var sam = person("id-sam", "Sam Carter", email: "sam@example.com")
        sam.directory = DirectoryDetails(jobTitle: "VP Finance", department: "Finance", photoURL: nil, source: .googleDirectory, updated: now)
        sam.company = "Northwind"
        sam.mergedFrom = [PersonID(rawValue: "id-samold")]
        var old = person("id-samold", "Samuel Carter")
        old.mergedInto = PersonID(rawValue: "id-sam")
        return [person("id-owner", owner, owner: true), sam, old, person("id-ana", "Ruiz, Ana", email: "ana@example.com"), person("id-lou", "Lou Park"),
                person("id-dana", "Dana Lee", off: true), person("id-lee1", "Lee Park", email: "lee@example.com"), person("id-lee2", "Lee Park")]
    }

    // MARK: Meetings

    struct Voice {
        var name: String
        var id: String?
        var lines: [String]
        /// The part of the meeting's length this voice talks.
        var share: Double
        /// The lines that start 3 s before the line before them ends, and outlast it.
        var cutsIn: Set<Int> = []
    }

    /// One written meeting: the owner is "me:A", the others "them:A", "them:B". The lines go round the voices in turn.
    static func call(_ id: String, daysAgo: Double, minutes: Int = 30, title: String, mine: Voice, others: [Voice], tags: [String] = []) -> CallRecord {
        let start = now.addingTimeInterval(-daysAgo * 86_400), length = Double(minutes * 60)
        var r = CallRecord(id: id, platform: .meet, bundleID: "b", start: start, end: start.addingTimeInterval(length), status: .written)
        r.calendarTitle = title
        r.tags = tags
        r.speakerNames = ["me:A": mine.name]
        r.speakerPeople = ["me:A": "id-owner"]
        let labels = ["A", "B", "C", "D"]
        for (i, v) in others.enumerated() {
            r.speakerNames["them:\(labels[i])"] = v.name
            if let pid = v.id { r.speakerPeople?["them:\(labels[i])"] = pid }
        }
        let voices = [mine] + others
        var at = 0.0
        for turn in 0..<(voices.map(\.lines.count).max() ?? 0) {
            for (v, voice) in voices.enumerated() where turn < voice.lines.count {
                let seconds = length * voice.share / Double(voice.lines.count)
                let from = voice.cutsIn.contains(turn) && at > 3 ? at - 3 : at
                r.utterances.append(Utterance(track: v == 0 ? .me : .them, speakerLabel: v == 0 ? "A" : labels[v - 1], start: from, end: from + seconds,
                                              text: voice.lines[turn]))
                at = from + seconds + 1
            }
        }
        return r
    }

    static let questions = ["And if the vendor date slips?", "Which quarter is that against?", "Who pulled this figure?", "Is that net of the refund?",
                            "As of which day is that?", "Can the forecast wait for Thursday?", "Did procurement see the draft?", "How sure is the estimate?"]

    /// Sam's lines in meeting `i`: enough words to be read, two phrases Sam says often, a question, and now and
    /// then a line that a fact or a point of the read stands on.
    static func samLines(_ i: Int) -> [String] {
        var lines = [neutral, questions[i % questions.count], neutral, neutral, neutral]
        if i % 3 == 0 { lines += ["Show me the number.", "Show me the number."] }
        if i % 4 == 1 { lines += ["Walk me through it.", "Walk me through it."] }
        if i % 2 == 0 { lines.append("Fair enough.") }
        if let special = special[i] { lines.append(special) }
        return lines
    }

    static let special: [Int: String] = [
        1: "I am going to Italy in January, two weeks in Puglia with the family.",
        2: "Before we pick a carrier I need the number for each lane.",
        3: "My daughter Mia started at the university this autumn.",
        5: "Send me the figures in writing before the meeting.",
        6: "Let me think about it, I will come back to you on Thursday.",
        8: "Okay, that I did not have, then yes.",
    ]

    static func sam(_ lines: [String], cutsIn: Set<Int> = [], share: Double = 0.59) -> Voice { Voice(name: "Sam Carter", id: "id-sam", lines: lines, share: share, cutsIn: cutsIn) }
    static func avery(_ share: Double = 0.32, cutsIn: Set<Int> = []) -> Voice {
        Voice(name: owner, id: "id-owner", lines: ["Shall we look at the budget?", neutral, neutral, neutral], share: share, cutsIn: cutsIn)
    }

    static func madeUpRecords() -> [CallRecord] {
        let oneToOne = ["Sam / Avery", "Budget check-in", "Forecast walk-through", "Vendor contract"]
        let groups = ["Finance review", "Quarter close with the platform group, procurement, and the regional finance leads", "Hiring plan"]
        let minutes = [30, 45, 25, 60, 30, 50, 40]
        let tags = [["Budget", "Forecast"], ["Hiring"], ["Vendors", "Budget"], ["Quarter close"], ["Board paper", "Forecast"]]
        var out: [CallRecord] = []
        var i = 0
        for (back, count) in weeks.reversed().enumerated() {
            for slot in 0..<count {
                let group = i % 4 == 3
                let shares = [(0.30, 0.60), (0.34, 0.57), (0.29, 0.62), (0.33, 0.58)][i % 4]
                var others = [sam(samLines(i), cutsIn: i % 2 == 0 ? [2] : [], share: group ? 0.38 : shares.1)]
                if group { others.append(Voice(name: "Lou Park", id: "id-lou", lines: Array(repeating: neutral, count: 4), share: 0.2)) }
                var r = call("c\(i)", daysAgo: Double(back * 7 + 1 + slot * 2), minutes: minutes[i % minutes.count],
                             title: group ? groups[(i / 4) % groups.count] : oneToOne[(i - i / 4) % oneToOne.count],
                             mine: avery(shares.0, cutsIn: i % 5 == 0 ? [1] : []), others: others, tags: tags[i % tags.count])
                if i == 0 { r.actionItems = [ActionItem(owner: "Sam Carter", task: "Send the vendor list", ownerID: "id-sam")] }
                if i == 1 { r.actionItems = [ActionItem(owner: owner, task: "Review the offer letter", ownerID: "id-owner")] }
                out.append(r)
                i += 1
            }
        }
        // Sam under the older record, before the bars begin.
        out.append(call("m0", daysAgo: 200, title: "Sam / Avery", mine: avery(),
                        others: [Voice(name: "Sam Carter", id: "id-samold", lines: [neutral, neutral, neutral, neutral, "We got a puppy last month, a beagle called Otto."], share: 0.59)]))
        // A meeting where Sam was only on the invite.
        var invited = call("inv", daysAgo: 40, minutes: 20, title: "All hands", mine: avery(0.1),
                           others: [Voice(name: "Pat Moss", id: nil, lines: ["Welcome."], share: 0.1)])
        invited.attendees = ["Sam Carter", "Pat Moss"]
        out.append(invited)
        for i in 0..<3 {
            out.append(call("a\(i)", daysAgo: Double(i * 7 + 2), title: "Ana / Avery", mine: avery(),
                            others: [Voice(name: "Ruiz, Ana", id: "id-ana", lines: Array(repeating: neutral, count: 4), share: 0.5)]))
        }
        for i in 0..<6 {
            out.append(call("d\(i)", daysAgo: Double(i * 7 + 3), title: "Dana / Avery", mine: avery(),
                            others: [Voice(name: "Dana Lee", id: "id-dana", lines: [neutral, neutral, neutral, neutral, "Circle back on that.", "Circle back on that.",
                                                                                    "My son Theo plays in the cup final on Saturday."], share: 0.5)]))
        }
        for i in 0..<3 {
            out.append(call("l\(i)", daysAgo: Double(i * 14 + 4), title: "Lee / Avery", mine: avery(),
                            others: [Voice(name: "Lee Park", id: "id-lee1", lines: Array(repeating: neutral, count: 4), share: 0.5)]))
        }
        out.append(wordBook)
        return out
    }

    /// A meeting with no Sam where other voices say each word of Sam's phrases once, as a sentence of its own, and
    /// then talk on: the words are ordinary words, and nobody else says a phrase.
    static var wordBook: CallRecord {
        let words = "Show. Me. The. Number. Walk. Through. It. Fair. Enough. Circle. Back. On. That."
        let talk = Array(repeating: neutral, count: 6)
        return call("book", daysAgo: 60, minutes: 60, title: "Vendor day", mine: Voice(name: owner, id: "id-owner", lines: [words] + talk, share: 0.2),
                    others: ["Pat Moss", "Kim Vale", "Speaker C"].map { Voice(name: $0, id: nil, lines: [words] + talk, share: 0.2) })
    }

    // MARK: Files

    init(root: URL) throws {
        paths = Paths(root: root)
        try paths.ensureDirectories()
        people = Self.madeUpPeople
        records = Self.madeUpRecords()
        try savePersonas()
        try saveSmallTalk()
        try saveCoach()
        try saveLists()
    }

    func record(_ id: String) -> CallRecord { records.first { $0.id == id }! }

    /// A pointer to the first line of a voice in a meeting that holds `words`.
    func pointer(_ call: String, _ words: String, key: String = "them:A") -> PersonaPointer {
        let r = record(call)
        return PersonaPointer(callID: call, utterance: r.utterances.first { $0.speakerKey == key && $0.text.contains(words) }!)
    }

    private func evidence(_ habits: [(String, String, Int)], key: String, prefix: String = "c") -> [PersonaEvidence] {
        habits.flatMap { dimension, value, calls in
            (0..<calls).map { i -> PersonaEvidence in
                let r = record("\(prefix)\(i)")
                return PersonaEvidence(callID: r.id, date: r.start, pointer: pointer(r.id, Self.neutral, key: key), dimension: dimension, value: value, strength: .clear,
                                       setting: PersonaExtractor.setting(r, owner: Self.owner), series: r.title)
            }
        }
    }

    static let samHabits = [("evidence", "numbers", 9), ("order", "answer_first", 8), ("risk", "downside_first", 6), ("decision", "asks_for_time", 6),
                            ("objection", "direct", 6), ("detail", "detail_first", 6)]
    static let ownerHabits = [("order", "path_first", 7), ("decision", "in_the_room", 6), ("risk", "upside_first", 6), ("objection", "direct", 6),
                              ("detail", "big_picture", 6)]
    static let sentences: [String: (String, String)] = [
        "evidence": ("When a figure comes up, Sam asks where it comes from.", "Bring the source of each figure."),
        "order": ("Sam asks for the answer before the reasons.", "Open with the answer."),
        "risk": ("Sam asks what can go wrong before the gain.", "Name the downside first."),
        "decision": ("Sam asks for time before a decision.", "Send the figures a day ahead."),
        "objection": ("Sam says no plainly when a plan does not hold.", "Ask for the objection early."),
        "detail": ("Sam goes to the rows before the total.", "Have the rows ready."),
    ]

    private func savePersonas() throws {
        let store = PersonaStore(paths: paths)
        func persona(_ id: String, habits: [(String, String, Int)], key: String, prefix: String = "c", texts: Bool = true) -> Persona {
            var p = Persona(person: id, updated: Self.now)
            p.evidence = evidence(habits, key: key, prefix: prefix)
            if texts {
                for (dimension, value, calls) in habits {
                    guard let s = Self.sentences[dimension] else { continue }
                    p.texts["\(id)|\(dimension)|\(value)|any"] = PersonaText(statement: s.0, soDoThis: s.1, rating: .medium, written: Self.now, calls: calls, counter: 0)
                }
            }
            return p
        }
        var sam = persona("id-sam", habits: Self.samHabits, key: "them:A")
        sam.archetype = PersonaArchetype(
            name: "The Auditor", line: "Sam checks the numbers before the story, looks at what can go wrong first, and seldom decides in the room.",
            superpower: "Finds the weak number in a plan before it costs money.", kryptonite: "A number that you cannot source. Sam stops listening there.",
            symbol: "scalemass", traits: ["id-sam|evidence|numbers|any", "id-sam|risk|downside_first|any", "id-sam|decision|asks_for_time|any"],
            superpowerTrait: "id-sam|evidence|numbers|any", kryptoniteTrait: "id-sam|risk|downside_first|any", written: Self.now,
            basis: ["evidence|numbers", "order|answer_first", "risk|downside_first"])
        try store.save(sam)
        try store.save(persona("id-owner", habits: Self.ownerHabits, key: "me:A", texts: false))
        try store.save(persona("id-dana", habits: [("order", "answer_first", 6), ("risk", "downside_first", 6)], key: "them:A", prefix: "d"))
        try store.save(persona("id-lee1", habits: [("order", "answer_first", 3)], key: "them:A", prefix: "l"))
        var ledger = PersonaLedger()
        for r in records { ledger.calls[r.id] = PersonaLedger.stamp(r, saved: CoachPeople(people: people), owner: Self.owner) }
        ledger.save(to: store.directory)
    }

    private func saveSmallTalk() throws {
        func fact(_ person: String, _ call: String, _ words: String, _ text: String, _ kind: SmallTalkFact.Kind, day: Date? = nil, ask: String? = nil) -> SmallTalkFact {
            SmallTalkFact(person: person, callID: call, date: record(call).start, pointer: pointer(call, words), text: text, kind: kind, day: day, ask: ask)
        }
        _ = try SmallTalkStore(paths: paths).add([
            fact("id-sam", "c1", "Italy", "Sam goes to Italy in January, two weeks in Puglia.", .trip, day: Self.now.addingTimeInterval(9 * 86_400), ask: "the trip to Italy"),
            fact("id-sam", "c3", "Mia", "Sam's daughter Mia started at the university this autumn.", .familyEvent, ask: "how Mia likes the university"),
            fact("id-samold", "m0", "puppy", "Sam got a puppy, a beagle called Otto.", .pet),
            fact("id-dana", "d0", "Theo", "Dana's son Theo plays in the cup final on Saturday.", .familyEvent, ask: "the cup final"),
        ])
    }

    /// Sam's read in the style of now, with moments in real lines and one moment whose line is gone.
    var samRead: PersonBrief {
        let gone = PersonaPointer(callID: "c9", at: 30, line: "000000000000")
        var insight = PersonBrief.Point(text: "Sam tests a plan by asking for the figure of each part. Until the figure is there, Sam holds back a view.",
                                        moments: [pointer("c2", "number for each lane"), pointer("c8", "did not have"), gone])
        insight.calls = 6
        var time = PersonBrief.Point(text: "\u{201C}Let me think about it\u{201D} is not a soft no. Sam comes back with a decision, most often in two days.",
                                     moments: [pointer("c6", "think about it")])
        time.calls = 4
        var advice = PersonBrief.Point(text: "Give Sam the figures in writing a day ahead, so the time to think is already used.",
                                       moments: [pointer("c5", "in writing")], say: "Here are the figures for each lane, as of Friday.", restsOn: insight.id)
        advice.calls = 3
        var brief = PersonBrief(headline: "Sam trusts a claim only after seeing the number behind it, and decides once the downside has a figure.",
                                sections: [PersonBrief.Section(title: "How Sam thinks", points: [insight, time]),
                                           PersonBrief.Section(title: "How to engage Sam", points: [advice])],
                                calls: 30, updated: Self.now)
        brief.headlineMoments = [pointer("c2", "number for each lane")]
        return brief
    }

    private func saveCoach() throws {
        var coach = CoachProfile()
        func note(_ name: String, _ id: String, _ brief: PersonBrief) {
            var n = CoachPerson(note: "\(name) NOTE", calls: brief.calls, lastSeen: Self.now)
            n.person = id
            n.brief = brief
            coach.people[name] = n
        }
        note("Sam Carter", "id-sam", samRead)
        note("Ruiz, Ana", "id-ana", PersonBrief(headline: "Ana OLDER READ", sections: [], calls: 3, updated: Self.now, style: 2))
        note("Dana Lee", "id-dana", PersonBrief(headline: "Dana READ", sections: [], calls: 6, updated: Self.now))
        note(Self.owner, "id-owner", PersonBrief(headline: "Avery works best from a short written plan.", sections: [], calls: 40, updated: Self.now,
                                                 style: PersonBrief.ownerStyle))
        coach.updateFacts(add: [CoachFact(kind: .relationship, text: "Sam leads the platform budget", person: "id-sam"),
                                CoachFact(kind: .relationship, text: "Dana FACT", person: "id-dana")], remove: [])
        try coach.save(to: paths.coach)
    }

    private func saveLists() throws {
        var book = NextTimeBook()
        _ = book.add("Ask about the hiring plan", personID: "id-sam", personName: "Sam Carter", at: Self.now)
        _ = book.add("Thank Sam for the vendor review", personID: "id-sam", personName: "Sam Carter", at: Self.now)
        try book.save(to: paths.nextTime)
        var commitments = CommitmentBook()
        var open = Commitment(text: "Share the forecast", to: "Sam Carter", callID: "c0", callTitle: "Sam / Avery", madeAt: Self.now.addingTimeInterval(-86_400), due: nil)
        open.toID = "id-sam"
        commitments.items = [open]
        try commitments.save(to: paths.commitments)
    }

    func tools(personas: Bool = true, smallTalk: Bool = true, leaving: Set<String>? = nil, records list: [CallRecord]? = nil, people list2: [Person]? = nil) -> ChatTools {
        var settings = ToolSettings()
        settings.smallTalk = smallTalk
        return ChatTools(records: list ?? records, owner: Self.owner, paths: paths, people: list2 ?? people, personaTraits: personas, settings: settings,
                         now: Self.now, leaving: leaving ?? [])
    }
}
