import Foundation

/// A short name for how a person works ("The Auditor"), with one sentence and two tiles, that a model invents from
/// the person's shown traits and code checks. Kept in the person's persona file. The rules here are pure: who has
/// one, when it is written again, what shows, and the owner's hand.
public struct PersonaArchetype: Codable, Equatable, Sendable {
    public static let defaultSymbol = "person.crop.circle"
    /// The symbols the model may pick: plain SF Symbols that say a way of working, none that judges.
    public static let symbols = [
        "magnifyingglass", "chart.bar", "hammer", "map", "shield", "bolt", "scalemass", "binoculars", "list.bullet.clipboard", "flag.checkered",
        "lightbulb", "compass.drawing", "target", "puzzlepiece", "leaf", "wrench.and.screwdriver", "ruler", "stopwatch", "checklist",
        "arrow.triangle.branch", "book", "key", "paperplane", "mountain.2",
    ]
    /// What the prompt asks for. The word check allows a little more (`PersonaWords`).
    public static let nameCharacters = 24
    public static let lineWords = 24
    public static let tileWords = 16
    /// A name the owner types.
    public static let ownerNameCharacters = 40
    /// After this many "Not right" in a row the person has no archetype until the traits change.
    public static let maxRefusals = 2
    static let keptRefusedNames = 12

    public var name: String
    public var line: String
    public var superpower: String
    public var kryptonite: String
    public var symbol: String
    /// The ids of up to three traits the name stands on, and the one trait of each tile.
    public var traits: [String]
    public var superpowerTrait: String?
    public var kryptoniteTrait: String?
    public var written: Date
    /// The three strongest shown traits when it was written, as "dimension|value".
    public var basis: [String]
    public var refusedNames: [String]
    /// The owner's "Not right" in a row.
    public var refusals: Int
    public var ownerNamed: Bool
    /// Why the word check refused the answer, by reason ("judging: bossy", "name form"). Nil when it passed. With
    /// the owner's name: the last rewrite was refused, and the sentence and the tiles of before stay.
    public var refused: [String]?
    /// Written from the person's read (`PersonPortraitWriter`), not from counted habits: no trait ids, no basis.
    /// It shows where the read shows.
    public var fromRead: Bool

    public init(name: String, line: String, superpower: String, kryptonite: String, symbol: String = PersonaArchetype.defaultSymbol, traits: [String] = [],
                superpowerTrait: String? = nil, kryptoniteTrait: String? = nil, written: Date, basis: [String] = [], refusedNames: [String] = [], refusals: Int = 0,
                ownerNamed: Bool = false, refused: [String]? = nil, fromRead: Bool = false) {
        self.name = name
        self.line = line
        self.superpower = superpower
        self.kryptonite = kryptonite
        self.symbol = symbol
        self.traits = traits
        self.superpowerTrait = superpowerTrait
        self.kryptoniteTrait = kryptoniteTrait
        self.written = written
        self.basis = basis
        self.refusedNames = refusedNames
        self.refusals = refusals
        self.ownerNamed = ownerNamed
        self.refused = refused
        self.fromRead = fromRead
    }

    enum CodingKeys: String, CodingKey {
        case name, line, superpower, kryptonite, symbol, traits, superpowerTrait, kryptoniteTrait, written, basis, refusedNames, refusals, ownerNamed, refused, fromRead
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        line = try c.decode(String.self, forKey: .line)
        superpower = try c.decodeIfPresent(String.self, forKey: .superpower) ?? ""
        kryptonite = try c.decodeIfPresent(String.self, forKey: .kryptonite) ?? ""
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? Self.defaultSymbol
        traits = try c.decodeIfPresent([String].self, forKey: .traits) ?? []
        superpowerTrait = try c.decodeIfPresent(String.self, forKey: .superpowerTrait)
        kryptoniteTrait = try c.decodeIfPresent(String.self, forKey: .kryptoniteTrait)
        written = try c.decode(Date.self, forKey: .written)
        basis = try c.decodeIfPresent([String].self, forKey: .basis) ?? []
        refusedNames = try c.decodeIfPresent([String].self, forKey: .refusedNames) ?? []
        refusals = try c.decodeIfPresent(Int.self, forKey: .refusals) ?? 0
        ownerNamed = try c.decodeIfPresent(Bool.self, forKey: .ownerNamed) ?? false
        refused = try c.decodeIfPresent([String].self, forKey: .refused)
        fromRead = try c.decodeIfPresent(Bool.self, forKey: .fromRead) ?? false
    }

    /// Nothing to show: never written, refused by the check, or emptied by the owner's "Not right".
    public var isEmpty: Bool { name.nonBlank == nil || line.nonBlank == nil }

    // MARK: Who has one, and when it is written

    /// At least 2 shown or confirmed traits in 2 different dimensions.
    public static func eligible(traits: [PersonaTrait]) -> Bool {
        Set(traits.filter(\.isShown).map(\.dimension)).count >= 2
    }

    /// The shown traits, the strongest first: by the confidence, then by the calls.
    public static func strongest(_ traits: [PersonaTrait]) -> [PersonaTrait] {
        traits.filter(\.isShown).sorted { (-$0.confidence, -$0.supportCalls, $0.id) < (-$1.confidence, -$1.supportCalls, $1.id) }
    }

    /// The three strongest shown traits, as "dimension|value".
    public static func basis(of traits: [PersonaTrait]) -> [String] {
        var out: [String] = []
        for t in strongest(traits) where out.count < 3 {
            let key = "\(t.dimension)|\(t.value)"
            if !out.contains(key) { out.append(key) }
        }
        return out
    }

    /// A name is not a mood: written when there is none yet, and again only when the basis changed. With the owner's
    /// own name too: then the name stays, and the sentence, the tiles, the chips, and the symbol are written again
    /// (`PersonaArchetypeWriter`). With the same basis only the owner's one "Not right" asks again: not two in a
    /// row, and not an answer that the word check refused. `hasRead`: the person has a read that shows; then the
    /// archetype is the portrait's, from the read, and the counted habits ask for none. One that was written from a
    /// read is never written over from the habits.
    public static func needsWrite(current: PersonaArchetype?, traits: [PersonaTrait], hasRead: Bool = false) -> Bool {
        guard !hasRead, current?.fromRead != true, eligible(traits: traits) else { return false }
        guard let a = current else { return true }
        if Set(a.basis) != Set(basis(of: traits)) { return true }
        return a.isEmpty && a.refusals < maxRefusals && a.refused == nil
    }

    /// An archetype that the owner's "Not right" emptied and that waits for another name.
    public var waitsForName: Bool { isEmpty && refusals < Self.maxRefusals && refused == nil }

    /// The archetype as the pages show it, or nil: not eligible, nothing written, or refused twice. The chips are
    /// the stored trait ids that are still shown traits. A tile whose trait no longer shows is empty: the owner's
    /// "never" to a habit must not leave a tile that rests on it. One written from the read needs no habit: it
    /// shows as it is, and the caller shows it only where the read shows.
    public static func shown(_ persona: Persona, traits: [PersonaTrait]) -> PersonaArchetype? {
        guard var a = persona.archetype, !a.isEmpty, a.refusals < maxRefusals else { return nil }
        if a.fromRead { return a.refused == nil ? a : nil }
        guard eligible(traits: traits) else { return nil }
        let shown = Set(traits.filter(\.isShown).map(\.id))
        a.traits = a.traits.filter(shown.contains)
        if let t = a.superpowerTrait, !shown.contains(t) {
            a.superpower = ""
            a.superpowerTrait = nil
        }
        if let t = a.kryptoniteTrait, !shown.contains(t) {
            a.kryptonite = ""
            a.kryptoniteTrait = nil
        }
        return a
    }

    // MARK: The owner's hand

    /// "Not right": the name is refused for good, and the texts go, so the next run asks for another one. False
    /// when nothing shows.
    @discardableResult
    public mutating func refuse(now: Date) -> Bool {
        guard !isEmpty else { return false }
        if let old = name.nonBlank, !refusedNames.contains(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) { refusedNames.append(old) }
        refusedNames = Array(refusedNames.suffix(Self.keptRefusedNames))
        refusals += 1
        name = ""
        line = ""
        superpower = ""
        kryptonite = ""
        symbol = Self.defaultSymbol
        traits = []
        superpowerTrait = nil
        kryptoniteTrait = nil
        ownerNamed = false
        refused = nil
        written = now
        return true
    }

    /// "Rename…": the owner's name stays for good and is not checked. The line and the tiles stay until the basis
    /// changes. False for an empty name, and when nothing shows.
    @discardableResult
    public mutating func rename(to typed: String, now: Date) -> Bool {
        let plain = typed.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let cut = String(plain.prefix(Self.ownerNameCharacters)).trimmingCharacters(in: .whitespaces)
        guard !cut.isEmpty, !isEmpty else { return false }
        name = cut
        ownerNamed = true
        refusals = 0
        refused = nil
        written = now
        return true
    }

    /// The trait ids under another person id: a record that another one took in is read by the id of now.
    func rekeyed(to person: String) -> PersonaArchetype {
        func key(_ id: String) -> String {
            ([person] + id.split(separator: "|", omittingEmptySubsequences: false).dropFirst().map(String.init)).joined(separator: "|")
        }
        var a = self
        a.traits = traits.map(key)
        a.superpowerTrait = superpowerTrait.map(key)
        a.kryptoniteTrait = kryptoniteTrait.map(key)
        return a
    }
}
