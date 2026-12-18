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

/// What the writer of a person's read gets, and nothing else: the five inputs of the design, with the person as
/// "P1", the owner as "Owner", every other person as "Other", each call as "C1" and each series as "S1". No name,
/// no meeting title, no summary. Each line of the person that a point can cite has an id ("M12") and stays in a
/// table with its pointer, its call, and its day, so code can check every citation.
///
/// Pure: the same records, persona files, and memory give the same pack.
public struct PersonReadEvidence: Sendable, Equatable {
    public static let maxMoments = 150
    public static let exchangeCalls = 10
    public static let exchangeCharacters = 30_000
    public static let exchangeWords = 25
    public static let exchangeDays = 365.0
    static let lineCharacters = 400
    static let contextCharacters = 240
    static let turnCharacters = 700

    public struct Call: Sendable, Equatable {
        public var id: String
        /// "C4": what the provider sees in place of the call.
        public var handle: String
        public var date: Date
        /// Days since 1970 in UTC, as the persona step counts a day.
        public var day: Int
        /// The persona step's series key, and its handle ("S2").
        public var series: String
        public var seriesHandle: String
        public var setting: PersonaSetting
    }

    public struct Line: Sendable, Equatable {
        /// "P1", "Owner", or "Other".
        public var who: String
        public var text: String
    }

    /// A habit value that the persona step counted a moment for.
    public struct Counted: Sendable, Equatable {
        public var dimension: String
        public var value: String
        public var strength: PersonaEvidence.Strength
    }

    /// One line of the person that a point can cite.
    public struct Moment: Sendable, Equatable, Identifiable {
        public var id: String
        public var pointer: PersonaPointer
        public var call: Call
        /// The person's words, with handles for names.
        public var text: String
        public var before: Line?
        public var after: Line?
        /// Empty for a line of an exchange that the persona step did not keep.
        public var habits: [Counted]
        public var role: PersonaEvidence.Role?
    }

    public struct ExchangeLine: Sendable, Equatable {
        public var who: String
        public var text: String
        /// The id of the moment, for a line of the person.
        public var moment: String?
    }

    /// A part of one call where the person reasons at length, with the lines around it. A nil line is a gap.
    public struct Exchange: Sendable, Equatable {
        public var call: Call
        public var lines: [ExchangeLine?]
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
    /// The person's name of now. Never sent: code puts the first name in place of "P1" after the checks.
    public var name: String
    public var bar: PersonReadBar
    /// The read calls, oldest first.
    public var calls: [Call]
    /// The moments the persona step kept, in the order they are sent: by habit, then by day.
    public var moments: [Moment]
    public var exchanges: [Exchange]
    /// The person's lines in the exchanges that are no kept moment: they can be cited too.
    public var lines: [Moment]
    public var habits: [Habit]
    public var talk: [Talk]
    public var confirmed: [String]
    public var notTrue: [String]
    /// The read of now, when it is in the style of now: hypotheses only.
    public var earlier: String?
    /// The points of the other people's reads, each list one person, with that person as P1: for the rule against
    /// a point that is written for everybody.
    public var otherReads: [[String]]
    /// For the word checks: the topic tags, the words of the meeting titles, and the other people's names.
    public var tags: Set<String>
    public var titleWords: Set<String>
    public var names: Set<String>

    /// Every line a point can cite, by its id.
    public var table: [String: Moment] {
        Dictionary((moments + lines).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public var first: String { name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name }

    /// The series the person is met in: a pattern needs two of them when there are two.
    public var seriesCount: Int { Set(calls.map(\.series)).count }

    /// Whether a pattern can stand on this pack at all: lines from 3 calls on 3 days. Below it no request is sent.
    public var canStand: Bool {
        let all = moments + lines
        return Set(all.map(\.call.id)).count >= PersonReadRules.patternCalls && Set(all.map(\.call.day)).count >= PersonReadRules.patternDays
    }

    /// "2026-03-02", from a day number: the same on each device.
    public static func dayText(_ day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(day) * 86_400))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
