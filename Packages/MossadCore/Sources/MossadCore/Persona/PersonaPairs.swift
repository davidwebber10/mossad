import Foundation

/// One sentence of "You and <first name>": how a habit of the owner sits beside the same kind of habit of the person.
public struct PersonaPair: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case differs, matches }

    public var id: String { dimension.rawValue }
    public var kind: Kind
    /// "You open with the path. Sam asks for the answer first."
    public var text: String
    /// One short instruction or reassurance.
    public var tip: String
    public var dimension: PersonaDimension
}

/// The sentences of "You and <first name>", from fixed words: the same on each day, and no model writes them. A tip
/// helps the person judge the idea well; it is never pressure, a trick of timing, or a way around their judgment.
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

    public static func rows(person: [PersonaTrait], owner: [PersonaTrait], first: String) -> [PersonaPair] {
        var out: [(pair: PersonaPair, confidence: Double, index: Int)] = []
        for (index, d) in dimensions.enumerated() {
            let theirs = person.filter { $0.dimension == d.rawValue && PersonaDials.counts($0) }
            let mine = owner.filter { $0.dimension == d.rawValue && PersonaDials.counts($0) }
            var best: (pair: PersonaPair, confidence: Double, key: String)?
            for p in theirs {
                for o in mine where p.condition == nil || o.condition == nil || p.condition == o.condition {
                    guard let pair = pair(d, owner: o.value, person: p.value, first: first) else { continue }
                    let confidence = min(p.confidence, o.confidence)
                    let key = o.id + p.id
                    if let b = best, (b.pair.kind == .differs ? 0 : 1, -b.confidence, b.key) <= (pair.kind == .differs ? 0 : 1, -confidence, key) { continue }
                    best = (pair, confidence, key)
                }
            }
            if let best { out.append((best.pair, best.confidence, index)) }
        }
        return out.sorted { ($0.pair.kind == .differs ? 0 : 1, -$0.confidence, $0.index) < ($1.pair.kind == .differs ? 0 : 1, -$1.confidence, $1.index) }
            .prefix(limit).map(\.pair)
    }

    /// A difference only for opposite values; two values that can both be a habit are neither.
    static func pair(_ d: PersonaDimension, owner o: String, person p: String, first: String) -> PersonaPair? {
        guard let mine = words[d]?[o], let theirs = words[d]?[p] else { return nil }
        func named(_ text: String) -> String { text.replacingOccurrences(of: name, with: first) }
        if o == p { return PersonaPair(kind: .matches, text: named(mine.both) + ".", tip: named(mine.matchTip), dimension: d) }
        guard PersonaDimension.contradicts(d.rawValue, o, p), let tip = tips[d]?[o]?[p] else { return nil }
        return PersonaPair(kind: .differs, text: mine.owner + ". " + named(theirs.person) + ".", tip: named(tip), dimension: d)
    }

    static let words: [PersonaDimension: [String: Words]] = [
        .order: [
            "answer_first": Words(owner: "You open with the answer", person: "{name} asks for the answer first",
                                  both: "You both open with the answer", matchTip: "Keep it short: the answer, then one reason."),
            "path_first": Words(owner: "You open with the path", person: "{name} asks to see the path first",
                                both: "You both open with the path", matchTip: "Take the steps in order, then say where they lead."),
            "options_first": Words(owner: "You open with the options", person: "{name} asks for the options first",
                                   both: "You both open with the options", matchTip: "Put the options side by side, then say which you prefer."),
            "material_before": Words(owner: "You send material before you meet", person: "{name} asks for material before the meeting",
                                     both: "You both like material before you meet", matchTip: "Send it a day ahead and keep the meeting for questions."),
            "live_walkthrough": Words(owner: "You walk through things live", person: "{name} asks to walk through it live",
                                      both: "You both like to walk through things live", matchTip: "Share your screen and stop for questions as you go."),
        ],
        .detail: [
            "big_picture": Words(owner: "You start with the big picture", person: "{name} asks for the big picture",
                                 both: "You both start with the big picture", matchTip: "Write down the details you agree on, so none get lost."),
            "detail_first": Words(owner: "You start with the details", person: "{name} asks for the details first",
                                  both: "You both start with the details", matchTip: "Say the point of the details before you go through them."),
            "high_then_deep": Words(owner: "You start high, then go deep", person: "{name} asks for the big picture, then the details",
                                    both: "You both start high, then go deep", matchTip: "Keep that order: a short summary, then the parts that matter."),
        ],
        .decision: [
            "in_the_room": Words(owner: "You decide in the room", person: "{name} decides in the room",
                                 both: "You both decide in the room", matchTip: "Bring what a choice needs, so you can decide together."),
            "asks_for_time": Words(owner: "You take time to decide", person: "{name} takes time to decide",
                                   both: "You both take time to decide", matchTip: "Agree on a date for the answer before you leave."),
            "needs_second_person": Words(owner: "You check with someone before you decide", person: "{name} checks with someone before deciding",
                                         both: "You both check with someone before you decide", matchTip: "Agree early on who else should see it."),
            "small_trial": Words(owner: "You like to try things small first", person: "{name} likes to try things small first",
                                 both: "You both like to try things small first", matchTip: "Agree on a small first step and what would show it works."),
        ],
        .risk: [
            "downside_first": Words(owner: "You look at the downside first", person: "{name} looks at the downside first",
                                    both: "You both look at the downside first", matchTip: "Name what you gain too, so it does not get lost."),
            "upside_first": Words(owner: "You look at the upside first", person: "{name} looks at the upside first",
                                  both: "You both look at the upside first", matchTip: "Name the main risk too, so it does not get lost."),
            "yes_if_reversible": Words(owner: "You say yes when a step can be undone", person: "{name} says yes when a step can be undone",
                                       both: "You both like a step that can be undone", matchTip: "Say how to undo each step before you start."),
        ],
        .objection: [
            "direct": Words(owner: "You say no plainly", person: "{name} says no plainly",
                            both: "You both say no plainly", matchTip: "Say your concerns early; you both take a plain no well."),
            "by_question": Words(owner: "You ask questions instead of saying no", person: "{name} asks questions instead of saying no",
                                 both: "You both ask questions instead of saying no", matchTip: "Answer each question fully; it may hold a concern."),
            "own_numbers": Words(owner: "You object with your own numbers", person: "{name} objects with their own numbers",
                                 both: "You both object with your own numbers", matchTip: "Put both sets of numbers side by side before you discuss them."),
            "silent_then_later": Words(owner: "You say little, then object later", person: "{name} says little, then objects later",
                                       both: "You both say little, then object later", matchTip: "Ask for concerns in the meeting and again a day later."),
            "more_work": Words(owner: "You ask for more work instead of saying no", person: "{name} asks for more work instead of saying no",
                               both: "You both ask for more work instead of saying no", matchTip: "Agree on the concern the extra work answers, and by when."),
        ],
        .pace: [
            "short_turns": Words(owner: "You speak in short turns", person: "{name} speaks in short turns",
                                 both: "You both speak in short turns", matchTip: "Sum up now and then, so the quick turns add up."),
            "long_turns": Words(owner: "You speak in long turns", person: "{name} speaks in long turns",
                                both: "You both speak in long turns", matchTip: "Leave pauses so each of you can come in."),
            "cuts_in": Words(owner: "You come in before others finish", person: "{name} comes in before others finish",
                             both: "You both come in before others finish", matchTip: "Let each other finish before you answer."),
            "waits": Words(owner: "You wait for a pause to speak", person: "{name} waits for a pause to speak",
                           both: "You both wait for a pause to speak", matchTip: "Ask for views, so a pause does not end the topic."),
        ],
    ]

    /// By the owner's value, then the person's.
    static let tips: [PersonaDimension: [String: [String: String]]] = [
        .order: [
            "answer_first": [
                "path_first": "Show {name} the steps that led to your answer.",
                "options_first": "Show {name} the options you weighed before your pick.",
                "material_before": "Send {name} your answer and its reasons a day ahead.",
                "live_walkthrough": "Walk {name} through it on screen, with your answer at the top.",
            ],
            "path_first": [
                "answer_first": "Say your answer in one sentence, then give the path.",
                "options_first": "Name the options first, then walk the path to your pick.",
                "material_before": "Write the path down and send it to {name} ahead.",
                "live_walkthrough": "Take {name} through the path live, on screen.",
            ],
            "options_first": [
                "answer_first": "Say your pick first, then show the other options.",
                "path_first": "Show how you found the options before you compare them.",
                "material_before": "Send the options to {name} before the meeting.",
                "live_walkthrough": "Go through the options live with {name}, one at a time.",
            ],
            "material_before": [
                "answer_first": "Put your answer in the first line of what you send.",
                "path_first": "Order what you send as steps, from the start to the answer.",
                "options_first": "Open what you send with the options side by side.",
                "live_walkthrough": "Keep the material, but walk {name} through it in the meeting.",
            ],
            "live_walkthrough": [
                "answer_first": "Say the answer before you share your screen.",
                "path_first": "Walk the steps in order and do not skip ahead.",
                "options_first": "Show the options first, then go through the one you prefer.",
                "material_before": "Send {name} the material a day before you walk through it.",
            ],
        ],
        .detail: [
            "big_picture": [
                "detail_first": "Bring the numbers and the steps; {name} will check them.",
                "high_then_deep": "Give the big picture, then be ready to go into the details.",
            ],
            "detail_first": [
                "big_picture": "Say the point in one sentence before the details.",
                "high_then_deep": "Open with a short summary, then go into the details.",
            ],
            "high_then_deep": [
                "big_picture": "Stop after the summary, and go deeper only if {name} asks.",
                "detail_first": "Keep the summary short and get to the details soon.",
            ],
        ],
        .decision: [
            "in_the_room": [
                "asks_for_time": "Do not ask {name} for a yes in the meeting; agree on a date.",
                "needs_second_person": "Ask {name} who else should see it, and include them early.",
                "small_trial": "Offer a small first step that {name} can try.",
            ],
            "asks_for_time": [
                "in_the_room": "Bring what a choice needs; {name} may be ready to decide then.",
                "needs_second_person": "Ask {name} who else should see it before the next meeting.",
                "small_trial": "Offer a small trial; {name} may want to try it first.",
            ],
            "needs_second_person": [
                "in_the_room": "Get the other view before you meet; {name} may decide in the room.",
                "asks_for_time": "Send {name} the material early, so there is time to think.",
                "small_trial": "Suggest a small first step that the right people can review.",
            ],
            "small_trial": [
                "in_the_room": "Bring a clear proposal; {name} may decide without a trial.",
                "asks_for_time": "Send the trial plan ahead and give {name} time to think.",
                "needs_second_person": "Ask {name} who else should see the trial plan.",
            ],
        ],
        .risk: [
            "downside_first": [
                "upside_first": "Say what you gain before you list the risks.",
                "yes_if_reversible": "Say how the step can be undone, next to the risks.",
            ],
            "upside_first": [
                "downside_first": "Name the risks and your plan for each one early.",
                "yes_if_reversible": "Say how the step can be undone if it does not work.",
            ],
            "yes_if_reversible": [
                "downside_first": "Name the risks plainly, even for a step you can undo.",
                "upside_first": "Say what the step gains, not only how to undo it.",
            ],
        ],
        .objection: [
            "direct": [
                "by_question": "Treat {name}'s questions as concerns and answer each one.",
                "own_numbers": "Ask for {name}'s numbers and compare them with yours.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and again a day later.",
                "more_work": "When {name} asks for more work, ask which concern it answers.",
            ],
            "by_question": [
                "direct": "Take a plain no from {name} as a view, and ask why.",
                "own_numbers": "Ask for {name}'s numbers and compare them with yours.",
                "silent_then_later": "Ask {name} for concerns directly; a quiet meeting is not a yes.",
                "more_work": "Ask which concern the extra work would answer.",
            ],
            "own_numbers": [
                "direct": "Take {name}'s plain no as a view, and ask what would change it.",
                "by_question": "Treat {name}'s questions as concerns and answer each one.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and again a day later.",
                "more_work": "Ask which concern the extra work would answer.",
            ],
            "silent_then_later": [
                "direct": "Expect a plain no from {name}, and say your own concerns too.",
                "by_question": "Answer {name}'s questions, and say your own concerns in the meeting.",
                "own_numbers": "Compare {name}'s numbers with yours, and say your concerns there.",
                "more_work": "Ask which concern the extra work answers, and say yours.",
            ],
            "more_work": [
                "direct": "Ask what would change {name}'s no before you ask for more work.",
                "by_question": "Treat {name}'s questions as concerns and answer each one.",
                "own_numbers": "Compare {name}'s numbers with yours before you ask for more.",
                "silent_then_later": "Ask {name} for concerns in the meeting, and again a day later.",
            ],
        ],
        .pace: [
            "short_turns": [
                "long_turns": "Give {name} time to finish a thought before you answer.",
                "cuts_in": "Let {name} come in, then finish your point.",
                "waits": "Leave a pause; {name} speaks when there is room.",
            ],
            "long_turns": [
                "short_turns": "Keep your turns short and stop for {name}'s reply.",
                "cuts_in": "Make your point early; {name} may come in before you finish.",
                "waits": "Stop after each point and ask {name} for a view.",
            ],
            "cuts_in": [
                "short_turns": "Let {name} finish; the turns are short.",
                "long_turns": "Let {name} finish the thought before you come in.",
                "waits": "Leave a pause and ask {name} for a view.",
            ],
            "waits": [
                "short_turns": "Come in when {name} stops; short turns leave room.",
                "long_turns": "When {name} pauses, say that you have a point.",
                "cuts_in": "Finish your point when {name} comes in early.",
            ],
        ],
    ]
}
