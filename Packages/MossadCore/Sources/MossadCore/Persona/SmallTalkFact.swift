import Foundation

/// One thing a person said about their own life outside work, as one short sentence. The words of the call are not
/// copied: the pointer finds the line, so the quote goes with the meeting. It stays on this Mac: it never syncs, and
/// no chat or other AI app reads it.
public struct SmallTalkFact: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case trip, familyEvent = "family_event", home, hobby, food, milestone, pet, other

        /// A kind of a later build reads as other.
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .other
        }
    }

    /// The person and the line: the same line of the same person is the same fact, also when it is read again.
    public var id: String
    public var person: String
    public var callID: String
    /// The start of the call.
    public var date: Date
    public var pointer: PersonaPointer
    /// "Sam goes to Italy in January for two weeks", with the person's first name.
    public var text: String
    public var kind: Kind
    /// A day the person named, at the start of that day.
    public var day: Date?
    /// "the trip to Italy": with none, the fact is never an "Ask about".
    public var ask: String?
    /// When the owner made a point of it: it asks no more.
    public var asked: Date?

    public init(person: String, callID: String, date: Date, pointer: PersonaPointer, text: String, kind: Kind, day: Date? = nil, ask: String? = nil) {
        id = Self.id(person: person, pointer: pointer)
        self.person = person
        self.callID = callID
        self.date = date
        self.pointer = pointer
        self.text = text
        self.kind = kind
        self.day = day
        self.ask = ask
    }

    static func id(person: String, pointer: PersonaPointer) -> String {
        "\(person)|\(pointer.callID)|\(Int((pointer.at * 1000).rounded()))|\(pointer.line)"
    }
}

/// One person's small talk: `<data root>/Coach/smalltalk/<person id>.json`.
public struct SmallTalkFile: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = SmallTalkFile.currentVersion
    public var person: String
    public var facts: [SmallTalkFact] = []
    /// The lines of the facts the owner deleted: the same line never gives a fact again.
    public var deleted: [PersonaPointer] = []

    public init(person: String) { self.person = person }

    enum CodingKeys: String, CodingKey { case version, person, facts, deleted }

    /// One entry of a later shape is left out; the rest stays.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        person = try c.decode(String.self, forKey: .person)
        facts = try c.decodeIfPresent(LossyArray<SmallTalkFact>.self, forKey: .facts)?.values ?? []
        deleted = try c.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: .deleted)?.values ?? []
    }

    var isNewer: Bool { version > Self.currentVersion }
}
