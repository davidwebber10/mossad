import Foundation

/// One sentence of "You and <first name>": how a habit of the owner sits beside the same kind of habit of the person.
public struct PersonaPair: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case differs, matches }

    /// One row for a dimension.
    public var id: String { dimension.rawValue }
    public var kind: Kind
    /// "You open with the path. Sam asks for the answer first." or "You both say no plainly."
    public var text: String
    /// One short instruction or reassurance.
    public var tip: String
    public var dimension: PersonaDimension

    public init(kind: Kind, text: String, tip: String, dimension: PersonaDimension) {
        self.kind = kind
        self.text = text
        self.tip = tip
        self.dimension = dimension
    }
}

/// The sentences of "You and <first name>", from fixed words: the same on each day, and no model writes them. What
/// a sentence says of the person is an act that a call shows, by the persona step's own word check. A tip helps the
/// person judge the idea well; it is never pressure, a trick of timing, or a way around their judgment.
public enum PersonaPairs {
    struct Words {
        /// "You open with the path"
        var owner: String
        /// "{name} asks for the answer first"
        var person: String
        /// "You both say no plainly"
        var both: String
        var matchTip: String
    }

    static let dimensions: [PersonaDimension] = [.order, .detail, .decision, .risk, .objection, .pace]
    static let limit = 3
    static let name = "{name}"
    /// The most words of a half or a "both" form, and of a tip.
    static let halfWords = 10
    static let tipWords = 14

    /// At most 3 rows, one for a dimension: differences first, then by the smaller of the two confidences. Only
    /// traits that are known of both (`PersonaDials.isKnown`). A habit of one setting says its setting. `oneOnOne`,
    /// when the caller knows it, puts the habits of the person's own setting first, as the Style dial reads them.
    ///
    /// `sides`: the dimensions where a portrait places one of the two (`PersonaDials.sides`). There the row is from
    /// the two sides, with the same fixed words, and the counted habits of that dimension say nothing: a match on
    /// one side, a difference on opposite sides, and no row when a side is not known or in the middle.
    public static func rows(person: [PersonaTrait], owner: [PersonaTrait], first: String, oneOnOne: Bool? = nil,
                            sides: [PersonaDimension: Sides] = [:]) -> [PersonaPair] {
        let first = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !first.isEmpty else { return [] }
        let own: PersonaSetting? = oneOnOne.map { $0 ? .oneOnOne : .group }
        var found: [(pair: PersonaPair, confidence: Double, index: Int)] = []
        for (index, d) in dimensions.enumerated() {
            if let placed = sides[d] {
                // A place is the model's reading of the whole read: it counts as sure.
                if let pair = pair(d, sides: placed, first: first) { found.append((pair, 1, index)) }
                continue
            }
            let theirs = person.filter { $0.dimension == d.rawValue && PersonaDials.isKnown($0) }
            let mine = owner.filter { $0.dimension == d.rawValue && PersonaDials.isKnown($0) }
            var best: (pair: PersonaPair, confidence: Double, rank: (Int, Int, Double, String))?
            for p in theirs {
                // A habit in 1:1s and one in groups do not meet.
                for o in mine where p.condition == nil || o.condition == nil || p.condition == o.condition {
                    guard let pair = pair(d, owner: o.value, person: p.value, first: first, ownerIn: o.condition, personIn: p.condition) else { continue }
                    let confidence = min(p.confidence, o.confidence)
                    let setting = p.condition ?? o.condition
                    let elsewhere = own != nil && setting != nil && setting != own
                    let rank = (elsewhere ? 1 : 0, pair.kind == .differs ? 0 : 1, -confidence, o.id + p.id)
                    if let best, best.rank <= rank { continue }
                    best = (pair, confidence, rank)
                }
            }
            if let best { found.append((best.pair, best.confidence, index)) }
        }
        return found.sorted { ($0.pair.kind == .differs ? 0 : 1, -$0.confidence, $0.index) < ($1.pair.kind == .differs ? 0 : 1, -$1.confidence, $1.index) }
            .prefix(limit).map(\.pair)
    }

    /// One side of a dial for one of the two, and the one setting it holds in when a counted habit says so.
    public struct Side: Equatable, Sendable {
        public var side: PersonaDial.Side
        public var setting: PersonaSetting?

        public init(side: PersonaDial.Side, setting: PersonaSetting? = nil) {
            self.side = side
            self.setting = setting
        }
    }

    public struct Sides: Equatable, Sendable {
        public var person: Side?
        public var owner: Side?

        public init(person: Side?, owner: Side?) {
            self.person = person
            self.owner = owner
        }
    }

    /// The value whose words say each end of a dial.
    static let ends: [PersonaDimension: (left: String, right: String)] = [
        .order: ("answer_first", "path_first"), .detail: ("big_picture", "detail_first"), .decision: ("in_the_room", "asks_for_time"),
        .risk: ("upside_first", "downside_first"), .objection: ("direct", "silent_then_later"), .pace: ("short_turns", "long_turns"),
    ]

    /// The rows from two places for a dimension and nothing else: the sentences of two portraits.
    public static func rows(person: [PersonaDimension: PersonaPortrait.Place], owner: [PersonaDimension: PersonaPortrait.Place], first: String) -> [PersonaPair] {
        var sides: [PersonaDimension: Sides] = [:]
        for d in dimensions {
            sides[d] = Sides(person: person[d]?.side.map { Side(side: $0) }, owner: owner[d]?.side.map { Side(side: $0) })
        }
        return rows(person: [], owner: [], first: first, sides: sides)
    }

    static func pair(_ d: PersonaDimension, sides: Sides, first: String) -> PersonaPair? {
        guard let p = sides.person, let o = sides.owner, let ends = ends[d] else { return nil }
        // A habit in 1:1s and one in groups do not meet.
        if let a = p.setting, let b = o.setting, a != b { return nil }
        func value(_ side: PersonaDial.Side) -> String { side == .left ? ends.left : ends.right }
        return pair(d, owner: value(o.side), person: value(p.side), first: first, ownerIn: o.setting, personIn: p.setting)
    }

    /// A match for one value, a difference only for opposite values; two values that can both be a habit of one
    /// person are neither. `ownerIn` and `personIn`: the one setting a habit holds in.
    static func pair(_ d: PersonaDimension, owner o: String, person p: String, first: String, ownerIn: PersonaSetting? = nil,
                     personIn: PersonaSetting? = nil) -> PersonaPair? {
        guard let mine = words[d]?[o], let theirs = words[d]?[p] else { return nil }
        func named(_ text: String) -> String { text.replacingOccurrences(of: name, with: first) }
        func inside(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
        if o == p {
            let text = (ownerIn ?? personIn).map { "\($0.pageWords), \(inside(mine.both))." } ?? mine.both + "."
            return PersonaPair(kind: .matches, text: text, tip: named(mine.matchTip), dimension: d)
        }
        guard PersonaDimension.contradicts(d.rawValue, o, p), let tip = tips[d]?[o]?[p] else { return nil }
        let text: String
        switch (ownerIn, personIn) {
        case (nil, nil): text = "\(mine.owner). \(named(theirs.person))."
        case let (setting?, nil): text = "\(setting.pageWords), \(inside(mine.owner)). \(named(theirs.person))."
        case let (nil, setting?): text = "\(mine.owner). \(setting.pageWords), \(named(theirs.person))."
        case let (setting?, _?): text = "\(setting.pageWords), \(inside(mine.owner)) and \(named(theirs.person))."
        }
        return PersonaPair(kind: .differs, text: text, tip: named(tip), dimension: d)
    }

    static let words: [PersonaDimension: [String: Words]] = [
        .order: [
            "answer_first": Words(owner: "You open with the answer", person: "{name} asks for the answer first",
                              both: "You both put the answer first", matchTip: "Give the answer in one sentence, then the reasons."),
            "path_first": Words(owner: "You open with the path", person: "{name} asks for the path before the answer",
                            both: "You both put the path first", matchTip: "Go through the steps in order, then say where they lead."),
            "options_first": Words(owner: "You open with the options", person: "{name} asks for the options first",
                               both: "You both put the options first", matchTip: "Lay out the options side by side, then say which one you prefer."),
            "material_before": Words(owner: "You send material before the meeting", person: "{name} asks for material before the meeting",
                                 both: "You both work from material sent before the meeting", matchTip: "Send it a day ahead and keep the meeting for questions."),
            "live_walkthrough": Words(owner: "You walk through things live", person: "{name} asks for a live walk-through",
                                  both: "You both go through things live", matchTip: "Share your screen and stop for questions as you go."),
        ],
        .detail: [
            "big_picture": Words(owner: "You stay with the big picture", person: "{name} asks about the big picture",
                             both: "You both stay with the big picture", matchTip: "Write down the details you agree on, so none get lost."),
            "detail_first": Words(owner: "You go to the details first", person: "{name} asks about the details first",
                              both: "You both go to the details first", matchTip: "Say the point of the details before you go through them."),
            "high_then_deep": Words(owner: "You start high, then go deep", person: "{name} asks for the big picture, then the details",
                                both: "You both start high, then go deep", matchTip: "Keep that order: a short summary, then the parts that matter."),
        ],
        .decision: [
            "in_the_room": Words(owner: "You decide in the room", person: "{name} decides in the room",
                             both: "You both decide in the room", matchTip: "Bring what the choice needs, so you can decide it together."),
            "asks_for_time": Words(owner: "You take time to decide", person: "{name} asks for time to decide",
                               both: "You both take time to decide", matchTip: "Agree on a date for the answer before the meeting ends."),
            "needs_second_person": Words(owner: "You check with someone before you decide", person: "{name} checks with someone before deciding",
                                     both: "You both check with someone before you decide", matchTip: "Agree early on who else should see it."),
            "small_trial": Words(owner: "You start with a small trial", person: "{name} asks for a small trial first",
                             both: "You both start with a small trial", matchTip: "Agree on a small first step and on what would show it works."),
        ],
        .risk: [
            "downside_first": Words(owner: "You look at the downside first", person: "{name} asks first what can go wrong",
                                both: "You both look at the downside first", matchTip: "Name what there is to gain too, so it does not get lost."),
            "upside_first": Words(owner: "You look at the upside first", person: "{name} asks first what there is to gain",
                              both: "You both look at the upside first", matchTip: "Name the main risk too, so it does not get lost."),
            "yes_if_reversible": Words(owner: "You say yes when a step can be undone", person: "{name} says yes when a step can be undone",
                                   both: "You both say yes when a step can be undone", matchTip: "Say how each step can be undone before you start."),
        ],
        .objection: [
            "direct": Words(owner: "You say no plainly", person: "{name} says no plainly",
                        both: "You both say no plainly", matchTip: "Say your concerns plainly and early, as {name} does."),
            "by_question": Words(owner: "You say no with a question", person: "{name} says no with a question",
                             both: "You both say no with a question", matchTip: "When either of you asks a question, check if it holds a concern."),
            "own_numbers": Words(owner: "You object with your own numbers", person: "{name} objects with numbers of their own",
                             both: "You both object with your own numbers", matchTip: "Put both sets of numbers side by side before you discuss them."),
            "silent_then_later": Words(owner: "You say no later, not in the room", person: "{name} says no later, not in the room",
                                   both: "You both say no later, not in the room", matchTip: "Ask each other for concerns in the meeting, and again a day later."),
            "more_work": Words(owner: "You ask for more work instead of a no", person: "{name} asks for more work instead of a no",
                           both: "You both ask for more work instead of a no", matchTip: "Agree on which concern the extra work answers, and by when."),
        ],
        .pace: [
            "short_turns": Words(owner: "You speak in short turns", person: "{name} speaks in short turns",
                             both: "You both speak in short turns", matchTip: "Sum up now and then, so the short turns add up."),
            "long_turns": Words(owner: "You speak in long turns", person: "{name} speaks in long turns",
                            both: "You both speak in long turns", matchTip: "Leave pauses, so each of you can come in."),
            "cuts_in": Words(owner: "You come in before others finish", person: "{name} comes in before others finish",
                         both: "You both come in before others finish", matchTip: "Let each other finish a thought before you answer."),
            "waits": Words(owner: "You wait for a pause to speak", person: "{name} waits for a pause to speak",
                       both: "You both wait for a pause to speak", matchTip: "Ask each other for a view, so a pause does not end the topic."),
        ],
    ]

    /// What the owner can do, by the owner's value, then the person's. Every pair has one, so a new pair of
    /// opposites needs no new words; only opposites make a row.
    static let tips: [PersonaDimension: [String: [String: String]]] = [
        .order: [
            "answer_first": [
                "path_first": "Show {name} the steps that led to your answer.",
                "options_first": "Show {name} the options you weighed before you give your answer.",
                "material_before": "Send {name} your answer and its reasons before the meeting.",
                "live_walkthrough": "Say your answer, then walk {name} through it on screen.",
            ],
            "path_first": [
                "answer_first": "Say your answer in one sentence, then give the path.",
                "options_first": "Name the options first, then the path to the one you prefer.",
                "material_before": "Write the path down and send it to {name} before the meeting.",
                "live_walkthrough": "Take {name} through the path live, on screen.",
            ],
            "options_first": [
                "answer_first": "Say which option you prefer first, then show the others.",
                "path_first": "Show how you got to the options before you compare them.",
                "material_before": "Send the options to {name} before the meeting.",
                "live_walkthrough": "Go through the options with {name} live, one at a time.",
            ],
            "material_before": [
                "answer_first": "Put your answer in the first line of what you send.",
                "path_first": "Order what you send as steps, from the start to the answer.",
                "options_first": "Open what you send with the options side by side.",
                "live_walkthrough": "Send the material, and also walk {name} through it in the meeting.",
            ],
            "live_walkthrough": [
                "answer_first": "Say the answer before you share your screen.",
                "path_first": "Walk through the steps in order, from the start to the answer.",
                "options_first": "Show the options first, then go through the one you prefer.",
                "material_before": "Send {name} the material a day before you walk through it.",
            ],
        ],
        .detail: [
            "big_picture": [
                "detail_first": "Bring the exact figures and steps; {name} asks about them first.",
                "high_then_deep": "Give the big picture, then be ready to go into the details.",
            ],
            "detail_first": [
                "big_picture": "Say the point in one sentence before you go to the details.",
                "high_then_deep": "Open with a short summary, then go into the details.",
            ],
            "high_then_deep": [
                "big_picture": "Stop after the summary, and go deeper only when {name} asks.",
                "detail_first": "Keep the summary short and get to the details soon.",
            ],
        ],
        .decision: [
            "in_the_room": [
                "asks_for_time": "Leave {name} time to think, and agree on a date for the answer.",
                "needs_second_person": "Ask {name} who else should see it, and bring them in early.",
                "small_trial": "Offer a small first step that {name} can try.",
            ],
            "asks_for_time": [
                "in_the_room": "Say that you need time, and give {name} a date for your answer.",
                "needs_second_person": "Ask {name} who else should see it while you think it over.",
                "small_trial": "Offer a small trial while you think the larger step over.",
            ],
            "needs_second_person": [
                "in_the_room": "Get the second view before you meet; {name} may decide in the room.",
                "asks_for_time": "Send {name} the material early, so there is time to think.",
                "small_trial": "Agree with {name} on a small first step that others can review.",
            ],
            "small_trial": [
                "in_the_room": "Bring a clear proposal; {name} may decide without a trial.",
                "asks_for_time": "Send the trial plan ahead and leave {name} time to think.",
                "needs_second_person": "Ask {name} who else should see the trial plan.",
            ],
        ],
        .risk: [
            "downside_first": [
                "upside_first": "Say what there is to gain before you list the risks.",
                "yes_if_reversible": "Say how the step can be undone, next to the risks.",
            ],
            "upside_first": [
                "downside_first": "Name the risks early, with your plan for each one.",
                "yes_if_reversible": "Say how the step can be undone if it does not work.",
            ],
            "yes_if_reversible": [
                "downside_first": "Name the risks plainly, also for a step that can be undone.",
                "upside_first": "Say what the step gains, not only how to undo it.",
            ],
        ],
        .objection: [
            "direct": [
                "by_question": "A question from {name} may hold a concern. Answer each one fully.",
                "own_numbers": "Ask for {name}'s numbers and compare them with yours.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and leave room for them later.",
                "more_work": "When {name} asks for more work, ask which concern it answers.",
            ],
            "by_question": [
                "direct": "Say your own no in plain words; {name} does the same.",
                "own_numbers": "Ask for {name}'s numbers and compare them with yours.",
                "silent_then_later": "Ask {name} for concerns in plain words. A quiet meeting is not a yes.",
                "more_work": "When {name} asks for more work, ask which concern it answers.",
            ],
            "own_numbers": [
                "direct": "Take a plain no from {name} as a view, and ask for the reasons.",
                "by_question": "A question from {name} may hold a concern. Answer each one fully.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and leave room for them later.",
                "more_work": "When {name} asks for more work, ask which concern it answers.",
            ],
            "silent_then_later": [
                "direct": "Say your concerns in the meeting; {name} says a plain no there too.",
                "by_question": "Answer {name}'s questions, and say your own concerns in the meeting.",
                "own_numbers": "Compare {name}'s numbers with yours, and say your concerns in the meeting.",
                "more_work": "Ask which concern the extra work answers, and say your own.",
            ],
            "more_work": [
                "direct": "Say your concern in plain words; {name} says a plain no too.",
                "by_question": "A question from {name} may hold a concern. Answer each one fully.",
                "own_numbers": "Compare {name}'s numbers with yours before you ask for more work.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and leave room for them later.",
            ],
        ],
        .pace: [
            "short_turns": [
                "long_turns": "Let {name} finish a thought before you answer.",
                "cuts_in": "Let {name} come in, then finish your point.",
                "waits": "Leave a pause; {name} speaks when there is room.",
            ],
            "long_turns": [
                "short_turns": "Keep your turns short, and stop for what {name} says.",
                "cuts_in": "Make your point early; {name} may come in before you finish.",
                "waits": "Stop after each point and ask {name} for a view.",
            ],
            "cuts_in": [
                "short_turns": "Let {name} finish. The turns are short.",
                "long_turns": "Let {name} finish the thought before you come in.",
                "waits": "Leave a pause, and ask {name} for a view.",
            ],
            "waits": [
                "short_turns": "Come in when {name} stops; short turns leave room.",
                "long_turns": "When {name} pauses, say that you have a point.",
                "cuts_in": "When {name} comes in early, finish your point after.",
            ],
        ],
    ]
}
