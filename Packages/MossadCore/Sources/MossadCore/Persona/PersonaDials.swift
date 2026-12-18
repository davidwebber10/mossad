import Foundation

/// One Style dial of the person page: a pair of opposite values, the person's dot and the owner's ring on one track.
public struct PersonaDial: Equatable, Sendable, Identifiable {
    public enum Side: String, Sendable { case left, right }

    /// The dimension's raw value.
    public var id: String
    public var left: String
    public var right: String
    /// 0 is the left end, 1 the right end; nil is not known.
    public var person: Double?
    public var owner: Double?
    /// The side with the stronger weight; nil for an even split or no dot.
    public var leans: Side?
    /// The person's trait the dot stands on, for the click that opens it on the Knowledge tab.
    public var traitID: String?
    /// "In your 1:1s" when the dot reads only one setting.
    public var help: String?
}

/// The six Style dials, by code only. Each side's weight is its days of moments with the recency weight of the
/// traits' counter-evidence (`PersonaTraits.weightedDays`).
public enum PersonaDials {
    struct Spec {
        var dimension: PersonaDimension
        var left: String
        var right: String
        var leftValues: Set<String>
        var rightValues: Set<String>
    }

    static let specs = [
        Spec(dimension: .order, left: "Answer first", right: "Path first", leftValues: ["answer_first"], rightValues: ["path_first"]),
        Spec(dimension: .detail, left: "Big picture", right: "Detail", leftValues: ["big_picture"], rightValues: ["detail_first"]),
        Spec(dimension: .decision, left: "Decides in the room", right: "Takes time", leftValues: ["in_the_room"], rightValues: ["asks_for_time"]),
        Spec(dimension: .risk, left: "Upside first", right: "Downside first", leftValues: ["upside_first"], rightValues: ["downside_first"]),
        Spec(dimension: .objection, left: "Says no plainly", right: "Says no later", leftValues: ["direct"], rightValues: ["silent_then_later", "by_question"]),
        Spec(dimension: .pace, left: "Short turns", right: "Long turns", leftValues: ["short_turns"], rightValues: ["long_turns"]),
    ]

    /// All on one side is this far from that end.
    static let endInset = 0.12

    public static func make(person: [PersonaTrait], owner: [PersonaTrait], oneOnOne: Bool) -> [PersonaDial] {
        specs.map { spec in
            let mine = place(spec, traits: person, oneOnOne: oneOnOne)
            let theirs = place(spec, traits: owner, oneOnOne: oneOnOne)
            return PersonaDial(id: spec.dimension.rawValue, left: spec.left, right: spec.right, person: mine?.at, owner: theirs?.at,
                               leans: mine?.leans, traitID: mine?.traitID, help: mine?.help)
        }
    }

    /// Whether a trait is known enough to stand on: shown or confirmed. Pace is measured by code and never shown on
    /// its own, so a pace trait counts with the show rule's days and number.
    static func counts(_ t: PersonaTrait) -> Bool {
        if t.isShown { return true }
        guard t.dimension == PersonaDimension.pace.rawValue, t.state != .rejected else { return false }
        return Set(t.support.map(\.day)).count >= 3 && t.confidence >= PersonaConfidence.threshold - 1e-9
    }

    private static func place(_ spec: Spec, traits: [PersonaTrait], oneOnOne: Bool) -> (at: Double, leans: PersonaDial.Side?, traitID: String?, help: String?)? {
        let all = traits.filter { $0.dimension == spec.dimension.rawValue && (spec.leftValues.contains($0.value) || spec.rightValues.contains($0.value)) }
        let conditions = Set(all.compactMap(\.condition))
        let setting: PersonaSetting? = conditions.isEmpty ? nil : (oneOnOne && conditions.contains(.oneOnOne) ? .oneOnOne : .group)
        let applies = all.filter { $0.condition == nil || $0.condition == setting }
        let known = applies.filter(counts)
        guard !known.isEmpty else { return nil }

        // The owner's "never" takes a trait's moments off the track.
        let moments = all.filter { $0.state != .rejected }.flatMap(\.support).filter { setting == nil || $0.setting == setting }
        guard let newest = moments.map(\.date).max() else { return nil }
        let left = PersonaTraits.weightedDays(moments.filter { spec.leftValues.contains($0.value) }, newest: newest)
        let right = PersonaTraits.weightedDays(moments.filter { spec.rightValues.contains($0.value) }, newest: newest)
        guard left + right > 0 else { return nil }

        let leans: PersonaDial.Side? = abs(left - right) < 1e-9 ? nil : (left > right ? .left : .right)
        let side = leans.map { $0 == .left ? spec.leftValues : spec.rightValues }
        let pick = known.filter { side?.contains($0.value) ?? true }.max { ($0.confidence, $1.id) < ($1.confidence, $0.id) }
        let help: String? = switch setting {
        case .oneOnOne: "In your 1:1s"
        case .group: "In group meetings"
        case nil: nil
        }
        return (endInset + (1 - 2 * endInset) * right / (left + right), leans, pick?.id, help)
    }
}
