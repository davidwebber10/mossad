import Foundation

/// One Style dial of the person page: a pair of opposite values, the person's dot and the owner's ring on one track.
public struct PersonaDial: Codable, Equatable, Sendable, Identifiable {
    public enum Side: String, Codable, Sendable { case left, right }

    /// The dimension's raw value.
    public var id: String
    public var left: String
    public var right: String
    /// 0 is the left end, 1 the right end; nil is not known.
    public var person: Double?
    public var owner: Double?
    /// The side of the person's dot with the stronger weight; nil for an even split or no dot.
    public var leans: Side?
    /// The person's trait that a click on the dot opens on the Knowledge tab: one that the tab shows. Nil for a dot
    /// that stands only on a trait the tab does not show: that dot is no button.
    public var traitID: String?
    /// "In your 1:1s" when the dot reads one setting only; "You: in your 1:1s" when only the ring does.
    public var help: String?
    /// The moment that a click on the dot opens, for a dot that the person's portrait places: the first of its
    /// moments whose line is still the person's. Nil for a counted dot and for a dot with no such moment.
    public var link: URL?

    public init(id: String, left: String, right: String, person: Double? = nil, owner: Double? = nil, leans: Side? = nil, traitID: String? = nil,
                help: String? = nil, link: URL? = nil) {
        self.id = id
        self.left = left
        self.right = right
        self.person = person
        self.owner = owner
        self.leans = leans
        self.traitID = traitID
        self.help = help
        self.link = link
    }
}

/// The six Style dials, by code only. Each side's weight is its days of moments, with the recency weight that the
/// traits give counter-evidence (`PersonaTraits.weightedDays`).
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

    /// `portrait` and `ownerPortrait`: where the People model placed the person and the owner (`PersonaPortrait`).
    /// For each dimension a portrait's place wins, and the counted habits fill in where it says nothing. `link`:
    /// the moment that a portrait's dot opens.
    public static func make(person: [PersonaTrait], owner: [PersonaTrait], oneOnOne: Bool, portrait: PersonaPortrait? = nil, ownerPortrait: PersonaPortrait? = nil,
                            link: (PersonaPortrait.Dial) -> URL? = { _ in nil }) -> [PersonaDial] {
        specs.map { spec in
            let id = spec.dimension.rawValue
            let ring = ownerPortrait?.dial(id).map { Place(at: $0.place.at, leans: $0.place.side) } ?? place(spec, traits: owner, oneOnOne: oneOnOne)
            if let placed = portrait?.dial(id) {
                return PersonaDial(id: id, left: spec.left, right: spec.right, person: placed.place.at, owner: ring?.at, leans: placed.place.side,
                                   help: help(dot: nil, ring: ring?.setting), link: link(placed))
            }
            let dot = place(spec, traits: person, oneOnOne: oneOnOne)
            return PersonaDial(id: id, left: spec.left, right: spec.right, person: dot?.at, owner: ring?.at, leans: dot?.leans,
                               traitID: dot?.traitID, help: help(dot: dot?.setting, ring: ring?.setting))
        }
    }

    /// For "You and <first name>": the side of each of the two on each dimension where a portrait places at least
    /// one of them, from the same source as that dimension's dial. Nil for a side that is not known or in the middle.
    public static func sides(person: [PersonaTrait], owner: [PersonaTrait], oneOnOne: Bool, portrait: PersonaPortrait?,
                             ownerPortrait: PersonaPortrait?) -> [PersonaDimension: PersonaPairs.Sides] {
        var out: [PersonaDimension: PersonaPairs.Sides] = [:]
        func side(_ placed: PersonaPortrait.Dial?, _ spec: Spec, _ traits: [PersonaTrait]) -> PersonaPairs.Side? {
            if let placed { return placed.place.side.map { PersonaPairs.Side(side: $0) } }
            let counted = place(spec, traits: traits, oneOnOne: oneOnOne)
            return counted?.leans.map { PersonaPairs.Side(side: $0, setting: counted?.setting) }
        }
        for spec in specs {
            let theirs = portrait?.dial(spec.dimension.rawValue), mine = ownerPortrait?.dial(spec.dimension.rawValue)
            guard theirs != nil || mine != nil else { continue }
            out[spec.dimension] = PersonaPairs.Sides(person: side(theirs, spec, person), owner: side(mine, spec, owner))
        }
        return out
    }

    /// Whether a trait is known enough for a dot or a sentence (`PersonaPairs`): shown or confirmed. Code measures
    /// pace and the show rule keeps it off the pages by itself, so a pace trait is known by that rule's own days
    /// and number.
    public static func isKnown(_ t: PersonaTrait) -> Bool {
        if t.isShown { return true }
        guard t.dimension == PersonaDimension.pace.rawValue, t.state != .rejected else { return false }
        return Set(t.support.map(\.day)).count >= 3 && t.confidence >= PersonaConfidence.threshold - 1e-9
    }

    struct Place {
        var at: Double
        var leans: PersonaDial.Side?
        /// The trait that a click on the dot opens in the Knowledge tab: one that the tab shows, else none. A dot can
        /// stand on a trait that is known and not shown (the pace, which code measures).
        var traitID: String?
        /// The one setting the moments are from, when a habit of this dial holds in one setting only.
        var setting: PersonaSetting?
    }

    static func place(_ spec: Spec, traits: [PersonaTrait], oneOnOne: Bool) -> Place? {
        let sides = spec.leftValues.union(spec.rightValues)
        let all = traits.filter { $0.dimension == spec.dimension.rawValue }
        // The owner's "never" takes a value off the track, also where it is another trait's counter-evidence.
        let refused = Set(all.filter { $0.state == .rejected }.map(\.value))
        let live = all.filter { sides.contains($0.value) && !refused.contains($0.value) }
        func known(in setting: PersonaSetting?) -> [PersonaTrait] {
            live.filter { t in
                guard isKnown(t) else { return false }
                guard let setting else { return true }
                return (t.condition == nil || t.condition == setting) && t.support.contains { $0.setting == setting }
            }
        }
        var setting: PersonaSetting?
        if live.contains(where: { $0.condition != nil }) {
            // The person's own setting first; the other one when nothing is known in it, and the help says which.
            let own: PersonaSetting = oneOnOne ? .oneOnOne : .group
            setting = [own, own == .oneOnOne ? .group : .oneOnOne].first { !known(in: $0).isEmpty }
            if setting == nil { return nil }
        }
        let standsOn = known(in: setting)
        guard !standsOn.isEmpty else { return nil }

        // A trait's support and its counter-evidence, each moment once: the caller may pass every trait or only the shown ones.
        let moments = Set(live.filter { setting == nil || $0.condition == nil || $0.condition == setting }.flatMap { $0.support + $0.counter })
            .filter { sides.contains($0.value) && !refused.contains($0.value) && (setting == nil || $0.setting == setting) }
        guard let newest = moments.map(\.date).max() else { return nil }
        let left = PersonaTraits.weightedDays(moments.filter { spec.leftValues.contains($0.value) }, newest: newest)
        let right = PersonaTraits.weightedDays(moments.filter { spec.rightValues.contains($0.value) }, newest: newest)
        guard left + right > 0 else { return nil }

        let leans: PersonaDial.Side? = abs(left - right) < 1e-9 ? nil : (left > right ? .left : .right)
        let leaning = leans.map { $0 == .left ? spec.leftValues : spec.rightValues } ?? sides
        let strongest = standsOn.filter(\.isShown).sorted { ($0.confidence, $1.id) > ($1.confidence, $0.id) }
        let pick = strongest.first(where: { leaning.contains($0.value) }) ?? strongest.first
        // Rounded far below what shows: the weights are sums in no fixed order, and the same moments must give the same place.
        let at = endInset + (1 - 2 * endInset) * (right / (left + right))
        return Place(at: (at * 1e9).rounded() / 1e9, leans: leans, traitID: pick?.id, setting: setting)
    }

    static func help(dot: PersonaSetting?, ring: PersonaSetting?) -> String? {
        let you = ring.map { "You: " + $0.pageWords.prefix(1).lowercased() + $0.pageWords.dropFirst() }
        guard let dot else { return you }
        guard let you, ring != dot else { return dot.pageWords }
        return dot.pageWords + " · " + you
    }
}

extension PersonaSetting {
    /// The words of the person page for a habit that holds in one setting only.
    var pageWords: String { self == .oneOnOne ? "In your 1:1s" : "In group meetings" }
}
