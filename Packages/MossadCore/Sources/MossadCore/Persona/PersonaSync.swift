import Foundation

/// The reduced copy that goes from the Mac to the iPhone, through the owner's server only: for each person the
/// shown traits, the card, and pointers to the moments. Built from a list of allowed fields: no hidden candidate,
/// no evidence, and no words of the person. The phone reads it and never sends it.
public struct SyncedPersonas: Codable, Equatable, Sendable {
    public static let fileName = "personas-shown.json"
    public static let currentVersion = 1

    /// The keys each level may have. A test fails when the payload has any other key.
    public static let allowedKeys: [String: Set<String>] = [
        "root": ["version", "personas"],
        "persona": ["person", "updated", "traits", "card", "calls", "oneCall"],
        "trait": ["id", "dimension", "value", "condition", "statement", "soDoThis", "confirmed", "confidence", "supportCalls", "counterCalls",
                  "moments", "counter", "lastSeen", "totalCalls"],
        "card": ["headline", "lines"],
        "line": ["kind", "text", "traits", "confidenceLine", "moment"],
        "pointer": ["callID", "at", "line"],
    ]

    public var version = SyncedPersonas.currentVersion
    public var personas: [PersonaSummary]

    public init(_ personas: [PersonaSummary]) {
        // Only people with something shown; the order is fixed, so the same read gives the same bytes.
        self.personas = personas.filter { !$0.traits.isEmpty }.sorted { $0.person < $1.person }
    }

    /// The phone's copy, or none.
    public static func load(from coach: URL) -> SyncedPersonas? {
        (try? Data(contentsOf: coach.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.callRecord.decode(SyncedPersonas.self, from: $0) }
    }

    public func summary(of person: String) -> PersonaSummary? { personas.first { $0.person == person } }
}

extension SharedPayload {
    /// The shown traits, from the Mac to the phone.
    public static func personas(_ personas: SyncedPersonas) -> SharedPayload {
        SharedPayload(kind: .personas, key: "personas", data: (try? JSONEncoder.callRecord.encode(personas)) ?? Data())
    }
}

/// The reads of all people, from the files on this Mac and the coach's answers: for the pages, Chat, other AI
/// apps, and the copy for the phone.
public enum PersonaReads {
    /// The people with a file, by the id of now: never the owner, whose own habits are read only by
    /// `ownerTraits`, and never a person who keeps no read.
    static func readable(_ store: PersonaStore, saved: CoachPeople) -> [String] {
        let off = saved.notProfiled.union([saved.owner].compactMap { $0 })
        return Set(store.people().map { saved.isEmpty ? $0 : saved.canonical($0) }).subtracting(off).sorted()
    }

    /// Each person with a file who is a live person here and keeps a read, by the id of now.
    /// `callsWith`: the calls with each person by id (`callsWith(_:saved:)`), for the counts.
    public static func all(paths: Paths, saved: CoachPeople, answers: [FindingAnswer], callsWith: [String: Int] = [:], readOnly: Bool = false) -> [String: PersonaSummary] {
        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly)
        var out: [String: PersonaSummary] = [:]
        for id in readable(store, saved: saved) {
            guard let name = saved.name(of: id), let persona = store.persona(of: id, saved: saved),
                  let summary = PersonaSummary.make(persona, answers: answers, name: name, callsWith: callsWith[id]) else { continue }
            out[id] = summary
        }
        return out
    }

    /// The written calls of each person, by id: who spoke, on a sure match.
    public static func callsWith(_ records: [CallRecord], saved: CoachPeople) -> [String: Int] {
        var out: [String: Int] = [:]
        for r in records where r.status == .written {
            var ids = Set((r.speakerPeople ?? [:]).values.filter(saved.knows).map(saved.canonical))
            for name in Set(r.speakerNames.values) { if let id = saved.id(of: name) { ids.insert(saved.canonical(id)) } }
            for id in ids { out[id, default: 0] += 1 }
        }
        return out
    }

    /// The traits that the deck may ask about, with candidates just below the line: only on the Mac, which has the
    /// evidence.
    /// `readOnly`: for Chat and other AI apps, which only read; a damaged file stays where it is for the app.
    public static func sources(paths: Paths, saved: CoachPeople, answers: [FindingAnswer], readOnly: Bool = false) -> [PersonaFindings.Source] {
        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly)
        var out: [PersonaFindings.Source] = []
        for id in readable(store, saved: saved) {
            guard let name = saved.name(of: id), let persona = store.persona(of: id, saved: saved) else { continue }
            out += PersonaTraits.build(persona, answers: answers).map { PersonaFindings.Source($0, name: name) }.filter(\.isAsked)
        }
        return out.sorted { $0.trait < $1.trait }
    }

    /// The words of a moment, from the call's record on disk: for a card's quote, never stored.
    public static func words(_ p: PersonaPointer, person: String, paths: Paths, saved: CoachPeople) -> String? {
        (try? CallRecord.load(from: paths.callDirectory(p.callID))).flatMap { p.utterance(in: $0, person: person, saved: saved)?.text }
    }

    /// One person's read, or nil.
    public static func one(_ id: String, paths: Paths, saved: CoachPeople, answers: [FindingAnswer]) -> PersonaSummary? {
        let id = saved.canonical(id)
        guard !saved.notProfiled.contains(id), id != saved.owner, let name = saved.name(of: id), let persona = PersonaStore(paths: paths).persona(of: id, saved: saved) else { return nil }
        return PersonaSummary.make(persona, answers: answers, name: name)
    }
}

extension PersonaReads {
    /// Every trait of one person, shown or not, with its moments for and against: for the Style dials, which weigh
    /// both sides. Empty for the owner (see `ownerTraits`) and for a person who keeps no read.
    public static func traits(of id: String, paths: Paths, saved: CoachPeople, answers: [FindingAnswer], readOnly: Bool = false) -> [PersonaTrait] {
        let id = saved.isEmpty ? id : saved.canonical(id)
        guard !saved.notProfiled.contains(id), id != saved.owner, saved.isEmpty || saved.name(of: id) != nil,
              let persona = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly).persona(of: id, saved: saved) else { return [] }
        return PersonaTraits.build(persona, answers: answers)
    }

    /// The owner's own habits, by the same rules and the same show rule as a person's, but with no sentence: every
    /// trait, shown or not (`isShown` says which). The one way in: they only feed the rings of the Style dials and
    /// the sentences of "You and <first name>", never a card, a findings card, an archetype, the phone, or a read
    /// for another AI app. Empty with no owner id or with the owner's own switch off.
    public static func ownerTraits(paths: Paths, saved: CoachPeople, answers: [FindingAnswer], readOnly: Bool = false) -> [PersonaTrait] {
        guard let owner = saved.owner.map(saved.canonical), !saved.notProfiled.contains(owner),
              let persona = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly).persona(of: owner, saved: saved) else { return [] }
        return PersonaTraits.build(persona, answers: answers, needsText: false)
    }
}

extension PersonaReads {
    /// The archetype of one person as the pages show it (`PersonaArchetype.shown`), or nil: none yet, not enough
    /// shown traits, refused twice, the owner, or a person who keeps no read.
    public static func archetype(of id: String, paths: Paths, saved: CoachPeople, answers: [FindingAnswer], readOnly: Bool = false) -> PersonaArchetype? {
        let id = saved.isEmpty ? id : saved.canonical(id)
        guard !saved.notProfiled.contains(id), id != saved.owner, saved.isEmpty || saved.name(of: id) != nil,
              let persona = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly).persona(of: id, saved: saved) else { return nil }
        return PersonaArchetype.shown(persona, traits: PersonaTraits.build(persona, answers: answers))
    }

    /// The shown archetype of each person who has one, by the id of now: for a list. Never the owner's.
    public static func archetypes(paths: Paths, saved: CoachPeople, answers: [FindingAnswer], readOnly: Bool = false) -> [String: PersonaArchetype] {
        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: readOnly)
        var out: [String: PersonaArchetype] = [:]
        for id in readable(store, saved: saved) {
            guard saved.name(of: id) != nil, let persona = store.persona(of: id, saved: saved), persona.archetype != nil else { continue }
            out[id] = PersonaArchetype.shown(persona, traits: PersonaTraits.build(persona, answers: answers))
        }
        return out
    }
}
