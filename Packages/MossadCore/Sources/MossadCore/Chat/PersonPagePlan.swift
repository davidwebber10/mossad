import Foundation

/// What the page of one person is made from, as cheap stamps and counters: the page is made again when one of
/// them changes, and never else.
public struct PersonPageInputs: Hashable, Sendable {
    /// The person id of now; nil for a name that is no saved person.
    public var person: String?
    public var name: String
    /// Counts every change of any meeting.
    public var records: Int
    /// The saved people's names and addresses.
    public var people: Int
    /// The coach's memory, the habits, and the owner's answers.
    public var coach: Int
    /// Whether the coach's reads of people show.
    public var reads: Bool
    /// "Remember small talk".
    public var smallTalk: Bool
    /// The count of the phrases that the page takes (`PersonPhraseCount.generation`).
    public var phrases: Int
    /// The owner's clicks on the page that changed a file.
    public var edits: Int

    public init(person: String?, name: String, records: Int, people: Int, coach: Int, reads: Bool, smallTalk: Bool, phrases: Int, edits: Int) {
        self.person = person
        self.name = name
        self.records = records
        self.people = people
        self.coach = coach
        self.reads = reads
        self.smallTalk = smallTalk
        self.phrases = phrases
        self.edits = edits
    }

    /// Whether the page of before may stay on the screen while the new one is made: only this person's own.
    public func keeps(_ page: PersonPageData?) -> Bool {
        guard let page, page.name == name else { return false }
        return person == nil || page.person == person
    }
}

/// When the signature phrases of all people are counted: once for each change of the records or the people, one
/// count at a time, and never while a call records.
public struct PersonPhraseCount: Equatable, Sendable {
    public struct Stamp: Hashable, Sendable {
        public var records: Int
        public var people: Int

        public init(records: Int, people: Int) {
            self.records = records
            self.people = people
        }
    }

    /// What the kept phrases were counted from.
    public private(set) var counted: Stamp?
    public private(set) var running: Stamp?
    /// Rises with each count that ended: a page made from an older count is made again.
    public private(set) var generation = 0

    public init() {}

    /// True when a count of `wanted` starts now. A change during a count waits for its end.
    public mutating func start(_ wanted: Stamp, recording: Bool) -> Bool {
        guard !recording, running == nil, counted != wanted else { return false }
        running = wanted
        return true
    }

    /// The count that ran ended, and its phrases are the kept ones.
    public mutating func finish() {
        guard let running else { return }
        counted = running
        self.running = nil
        generation += 1
    }
}

/// The parts of the Overview under "Next time I see", by the names of the preview hook `MOSSAD_PERSON_SCROLL`.
public enum PersonPagePart: String, CaseIterable, Hashable, Sendable {
    case read, style, pairs, smallTalk = "smalltalk", phrases, pulse, numbers

    /// The hook's value, in any case and with spaces around it; nil for a name that is no part.
    public init?(hook: String) {
        self.init(rawValue: hook.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
