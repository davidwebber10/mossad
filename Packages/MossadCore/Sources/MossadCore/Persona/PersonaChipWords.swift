import Foundation

/// The short words of a habit on a chip of the archetype card: "Needs numbers". Fixed words for every fixed value,
/// so a chip reads the same on each day; a free label keeps its own words.
public enum PersonaChipWords {
    static let table: [PersonaDimension: [String: String]] = [
        .order: ["answer_first": "Answer first", "path_first": "Path first", "options_first": "Options first", "material_before": "Reads ahead",
                 "live_walkthrough": "Live walkthrough"],
        .detail: ["big_picture": "Big picture", "detail_first": "Detail first", "high_then_deep": "Top line, then depth"],
        .evidence: ["numbers": "Needs numbers", "comparison": "Needs a comparison", "earlier_case": "Needs an earlier case", "demonstration": "Needs a demo",
                    "named_owner": "Needs a named owner", "chain_of_reasons": "Needs the reasons"],
        .decision: ["in_the_room": "Decides in the room", "asks_for_time": "Asks for time", "needs_second_person": "Needs a second person",
                    "small_trial": "Starts with a trial"],
        .risk: ["downside_first": "Downside first", "upside_first": "Upside first", "yes_if_reversible": "Yes if reversible"],
        .objection: ["direct": "Says no plainly", "by_question": "Objects by question", "own_numbers": "Counters with numbers",
                     "silent_then_later": "Says no later", "more_work": "Asks for more work"],
        .trust: ["follow_through": "Trusts follow-through", "unknowns_admitted": "Trusts admitted unknowns", "numbers_checked": "Trusts checked numbers",
                 "early_notice": "Trusts early notice"],
        .pace: ["short_turns": "Short turns", "long_turns": "Long turns", "cuts_in": "Cuts in", "waits": "Waits to speak"],
        .authority: ["decides_alone": "Decides alone", "refers_up": "Refers up", "refers_to_expert": "Asks the expert", "group_agreement": "Wants the group's yes"],
        .drivers: ["cost": "Watches cost", "time": "Watches time", "customer": "Customer first", "quality": "Quality first", "team_load": "Protects the team",
                   "risk_rules": "Follows the rules", "growth": "Wants growth"],
        .expects: ["material_ahead": "Wants material ahead", "short_updates": "Wants short updates", "recommendation_first": "Wants a recommendation",
                   "owner_and_date": "Wants owner and date", "promises_kept": "Wants promises kept", "early_warning": "Wants early warning",
                   "written_recap": "Wants a recap", "prepared_numbers": "Wants numbers ready"],
    ]

    public static func words(dimension: String, value: String) -> String {
        if let fixed = PersonaDimension(rawValue: dimension).flatMap({ table[$0]?[value] }) { return fixed }
        let plain = PersonaDimension.words(value)
        return plain.prefix(1).uppercased() + plain.dropFirst()
    }
}
