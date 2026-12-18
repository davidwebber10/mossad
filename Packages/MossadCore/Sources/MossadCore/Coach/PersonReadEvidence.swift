import Foundation

/// Who gets a read: enough calls, on enough days, with enough of the person's own talk. Below it the page says how
/// far it is and shows no read.
public struct PersonReadBar: Sendable, Equatable {
    public static let calls = 5
    public static let days = 5
    public static let talkMinutes = 30

    /// The read calls: the calls the persona step read in which the person is one of its subjects.
    public var calls: Int
    public var days: Int
    public var talkSeconds: TimeInterval

    public init(calls: Int, days: Int, talkSeconds: TimeInterval) {
        self.calls = calls
        self.days = days
        self.talkSeconds = talkSeconds
    }

    public var isMet: Bool { calls >= Self.calls && days >= Self.days && talkSeconds >= Double(Self.talkMinutes) * 60 }

    /// "Mossad needs more calls with Sam for a read: 3 of 5". Nil when the bar is met.
    public func line(first: String) -> String? {
        if calls < Self.calls { return "Mossad needs more calls with \(first) for a read: \(calls) of \(Self.calls)" }
        if days < Self.days { return "Mossad needs calls with \(first) on more days for a read: \(days) of \(Self.days)" }
        let minutes = Int(talkSeconds / 60)
        if minutes < Self.talkMinutes { return "Mossad needs to hear more of \(first) for a read: \(minutes) of \(Self.talkMinutes) minutes" }
        return nil
    }
}

/// What the writer of a person's read gets, and nothing else: the person's conversations themselves, then a short
/// index (the talk numbers and the counted habits beside the other people's), and what the owner confirmed and
/// refused. The person is "P1", the owner is "Owner", another person of a call is "Other 2", each call is "C4" and
/// each series is "S2". No meeting title, no summary, and no name but the person's first name on one line. Each line of the person has an id ("C4L17": call 4,
/// the person's line 17) and stays in a table with its pointer, so code can verify every citation.
///
/// Pure: the same records, persona files, and memory give the same pack.
public struct PersonReadEvidence: Sendable, Equatable {
    /// The characters of conversations that a model with a large context gets. The newest calls go in whole until
    /// the next one does not fit. A model with a small context gets less: `PersonReadWriter` asks it how much.
    public static let packCharacters = 600_000
    /// In a group call, the lines of the others that stay before and after each line of the person.
    static let linesBefore = 6
    static let linesAfter = 3
    /// A longer line of another person keeps its start and its end: the person answers the end.
    static let otherCharacters = 1_500
    static let otherHead = 500
    /// The line ids that the index names for one habit.
    static let habitLines = 12

    public struct Call: Sendable, Equatable {
        public var id: String
        /// "C4": what the provider sees in place of the call. C1 is the oldest read call.
        public var handle: String
        public var date: Date
        /// Days since 1970 in UTC, as the persona step counts a day.
        public var day: Int
        /// The persona step's series key, and its handle ("S2").
        public var series: String
        public var seriesHandle: String
        public var setting: PersonaSetting
        /// The voices of the call, the owner's and the person's too.
        public var people: Int
    }

    /// One line of a conversation. `id` only on a line of the person.
    public struct Line: Sendable, Equatable {
        /// "P1", "Owner", "Other", or "Other 2".
        public var who: String
        public var text: String
        public var id: String?
    }

    /// One call as the writer reads it, in the order of time. A nil line is a part that was left out.
    public struct Conversation: Sendable, Equatable {
        public var call: Call
        public var lines: [Line?]
        /// What it takes of the budget.
        public var characters: Int
    }

    /// One line of the person that a point can cite.
    public struct Moment: Sendable, Equatable, Identifiable {
        public var id: String
        public var pointer: PersonaPointer
        public var call: Call
    }

    /// How the other people of the owner show a habit: the people with enough read calls, how many of them show it
    /// (in 2 calls or more), and the median share of calls among those who do.
    public struct Others: Sendable, Equatable {
        public var people: Int
        public var show: Int
        public var medianRate: Double?
        public var isCommon: Bool { show * 2 > people }
    }

    /// One counted habit value with its numbers.
    public struct Habit: Sendable, Equatable {
        public var dimension: String
        public var value: String
        /// "n of m calls".
        public var calls: Int
        public var of: Int
        /// The calls that show an opposite value and not this one.
        public var against: Int
        public var condition: PersonaSetting?
        public var oneOnOne: Int
        public var group: Int
        public var series: Int
        /// Nil with no other person to compare with: unknown, not "nobody".
        public var others: Others?
        /// The ids of P1's lines that were counted for it, the newest first.
        public var lines: [String] = []

        public var key: String { "\(dimension)|\(value)" }
        public var rate: Double { of > 0 ? Double(calls) / Double(of) : 0 }
    }

    /// One talk number of the person, by the rules of `MeetingFacts`, beside the median of the other people.
    public struct Talk: Sendable, Equatable {
        public var metric: PersonMetric
        /// True for 1:1s only, false for groups only, nil for every call.
        public var oneOnOne: Bool?
        public var value: Double
        public var meetings: Int
        public var others: Double?
        public var people: Int
    }

    public var person: String
    /// The person's name of now. Only the first name is sent, on one line; code puts it in place of "P1" at the end.
    public var name: String
    public var bar: PersonReadBar
    /// The read calls, oldest first.
    public var calls: [Call]
    /// The calls of the pack, the newest first.
    public var conversations: [Conversation]
    /// The older read calls that the budget left out. 0 for a pack as `build` makes it.
    public var left = 0
    /// Each line of the person in `conversations`, by its id.
    public var table: [String: Moment]
    public var habits: [Habit]
    public var talk: [Talk]
    public var confirmed: [String]
    public var notTrue: [String]
    /// The read of now, when it is in the style of now: hypotheses only.
    public var earlier: String?
    /// The other people's names: a point that holds one is not shown.
    public var names: Set<String>

    public var first: String { name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name }

    /// The characters of the conversations.
    public var characters: Int { conversations.reduce(0) { $0 + $1.characters } }

    /// Whether a pattern can stand on this pack at all: lines of the person from 3 calls on 3 days. Below it no
    /// request is sent.
    public var canStand: Bool {
        let own = conversations.filter { c in c.lines.contains { $0?.id != nil } }.map(\.call)
        return own.count >= PersonReadRules.patternCalls && Set(own.map(\.day)).count >= PersonReadRules.patternDays
    }

    /// The pack within a budget of characters: the newest calls whole, until the next one does not fit.
    public func fitted(to budget: Int) -> PersonReadEvidence {
        var out = self, size = 0, kept = 0
        for c in conversations {
            guard size + c.characters <= budget else { break }
            size += c.characters
            kept += 1
        }
        guard kept < conversations.count else { return self }
        out.conversations = Array(conversations.prefix(kept))
        out.left = left + conversations.count - kept
        let ids = Set(out.conversations.flatMap { $0.lines.compactMap { $0?.id } })
        out.table = table.filter { ids.contains($0.key) }
        out.habits = habits.map { habit in
            var habit = habit
            habit.lines = habit.lines.filter(ids.contains)
            return habit
        }
        return out
    }

    /// "2026-03-02", from a day number: the same on each device.
    public static func dayText(_ day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(day) * 86_400))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
