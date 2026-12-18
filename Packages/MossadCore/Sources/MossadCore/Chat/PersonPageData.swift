import Foundation

/// Everything the person page shows about one person beyond the lists of now: the archetype, the dials, "You and
/// them", the pulse, the phrases, small talk, and the coach's read. Made once by `ChatTools.personPage`, so the
/// Mac's page, the profile PDF, and `read_person` say the same. A part with nothing to show is nil or empty.
public struct PersonPageData: Codable, Equatable, Sendable {
    /// What stands behind the archetype: a counted habit, "Needs numbers · 9 calls", or a chip of the person's
    /// portrait, which has its words alone.
    public struct Chip: Codable, Equatable, Sendable, Identifiable {
        /// A habit's trait id: the Knowledge tab opens at it. A portrait's chip: its place in the list.
        public var id: String
        public var words: String
        /// The calls of a counted habit. Nil for a portrait's chip.
        public var calls: Int?
        /// The moment that a portrait's chip opens: the first of its moments whose line is still the person's.
        public var link: URL?

        public init(id: String, words: String, calls: Int? = nil, link: URL? = nil) {
            self.id = id
            self.words = words
            self.calls = calls
            self.link = link
        }

        public var callsText: String? { calls.map { "\($0) \($0 == 1 ? "call" : "calls")" } }
    }

    /// The owner's number and the person's.
    public struct Two: Codable, Equatable, Sendable {
        public var you: Double
        public var them: Double

        public init(you: Double, them: Double) {
            self.you = you
            self.them = them
        }
    }

    /// The numbers of "You and <first>". Each is nil when the meetings cannot give it, never 0.
    public struct Talk: Codable, Equatable, Sendable {
        /// Each one's part of what the two said, 0 to 1.
        public var share: Two?
        /// Whether `share` is of the 1:1s. False: of every meeting together.
        public var shareOfOneOnOnes: Bool
        /// "of the talk in your 1:1s".
        public var caption: String?
        /// Cut-ins on the other for each hour together.
        public var cutIns: Two?
        /// Questions for each call together.
        public var questions: Two?

        public init(share: Two? = nil, shareOfOneOnOnes: Bool = true, caption: String? = nil, cutIns: Two? = nil, questions: Two? = nil) {
            self.share = share
            self.shareOfOneOnOnes = shareOfOneOnOnes
            self.caption = caption
            self.cutIns = cutIns
            self.questions = questions
        }

        public static let oneOnOnesCaption = "of the talk in your 1:1s"
        public static let togetherCaption = "of what you two said in your meetings together"

        public var isEmpty: Bool { share == nil && cutIns == nil && questions == nil }

        /// "You 32% · Sam 68% of the talk in your 1:1s".
        public func shareLine(first: String) -> String? {
            guard let share, let caption else { return nil }
            return "You \(Self.percent(share.you)) · \(first) \(Self.percent(share.them)) \(caption)"
        }

        public static func percent(_ part: Double) -> String { "\(Int((part * 100).rounded()))%" }
        /// "4", and "0.5" under 1 where a whole number would say none.
        public static func number(_ value: Double) -> String {
            value > 0 && value < 0.95 ? String(format: "%.1f", value) : "\(Int(value.rounded()))"
        }
    }

    /// One moment a point of the read stands on, with its words as the record has them now.
    public struct Proof: Codable, Equatable, Sendable, Identifiable {
        public var callID: String
        /// The second of the recording.
        public var at: TimeInterval
        /// The start of the call.
        public var day: Date
        public var words: String
        /// Plays the moment.
        public var link: URL?

        public init(callID: String, at: TimeInterval, day: Date, words: String, link: URL?) {
            self.callID = callID
            self.at = at
            self.day = day
            self.words = words
            self.link = link
        }

        public var id: String { "\(callID)|\(Int(at.rounded(.down)))" }
    }

    /// What the page shows with one point of the read, by the point's id.
    public struct PointDetail: Codable, Equatable, Sendable {
        /// The id that "Not right" names.
        public var id: String
        /// "in 6 of 30 calls". Nil when the read does not say.
        public var count: String?
        /// The moments whose line the records still have. Empty: the point shows with no proof.
        public var proofs: [Proof]
        /// How many moments the read names, also the ones whose line is gone.
        public var moments: Int

        public init(id: String, count: String? = nil, proofs: [Proof] = [], moments: Int = 0) {
            self.id = id
            self.count = count
            self.proofs = proofs
            self.moments = moments
        }
    }

    /// The person id of now.
    public var person: String
    /// The name of now.
    public var name: String
    /// The given name the page says.
    public var first: String
    public var isOwner: Bool
    /// Two live saved people have this name: what is kept by a name can be the other one's, so only the pulse shows.
    public var sharedName: Bool
    /// Whether the coach's read of this person shows in this place.
    public var showsRead: Bool
    /// Whether the owner meets the person mostly alone: the setting the dials and the pairs read first.
    public var oneOnOne: Bool
    public var archetype: PersonaArchetype?
    public var archetypeChips: [Chip]
    /// The calls with moments of the person, for "From 14 calls". Nil with no archetype.
    public var archetypeCalls: Int?
    public var dials: [PersonaDial]
    public var pairs: [PersonaPair]
    public var talk: Talk?
    public var pulse: PersonPulse?
    public var phrases: [SignaturePhrase]
    public var smallTalk: [SmallTalkFact]
    public var askAbout: [SmallTalkFact]
    public var read: PersonBrief?
    /// A detail for the headline and for each point of `read`, by `id(of:)`.
    public var readPoints: [String: PointDetail]
    /// Under the bar: "Mossad needs more calls with Sam for a read: 3 of 5". Over it, after a request that failed:
    /// "The coach could not write a read of Sam. It tries again within a day."
    public var readNeeds: String?
    /// Over the bar with no read yet: "The coach is reading your calls with Sam."
    public var readComing: String?
    /// Over the bar while the first reads wait for the owner: "Mossad writes this read after your yes in Settings › Coach."
    public var readNeedsYes: String?

    public init(person: String, name: String, first: String, isOwner: Bool = false, sharedName: Bool = false, showsRead: Bool = false,
                oneOnOne: Bool = false, archetype: PersonaArchetype? = nil, archetypeChips: [Chip] = [], archetypeCalls: Int? = nil,
                dials: [PersonaDial] = [], pairs: [PersonaPair] = [], talk: Talk? = nil, pulse: PersonPulse? = nil, phrases: [SignaturePhrase] = [],
                smallTalk: [SmallTalkFact] = [], askAbout: [SmallTalkFact] = [], read: PersonBrief? = nil, readPoints: [String: PointDetail] = [:],
                readNeeds: String? = nil, readComing: String? = nil, readNeedsYes: String? = nil) {
        self.person = person
        self.name = name
        self.first = first
        self.isOwner = isOwner
        self.sharedName = sharedName
        self.showsRead = showsRead
        self.oneOnOne = oneOnOne
        self.archetype = archetype
        self.archetypeChips = archetypeChips
        self.archetypeCalls = archetypeCalls
        self.dials = dials
        self.pairs = pairs
        self.talk = talk
        self.pulse = pulse
        self.phrases = phrases
        self.smallTalk = smallTalk
        self.askAbout = askAbout
        self.read = read
        self.readPoints = readPoints
        self.readNeeds = readNeeds
        self.readComing = readComing
        self.readNeedsYes = readNeedsYes
    }

    /// The id of a point of the read: its own, or the one its words give.
    public static func id(of point: PersonBrief.Point) -> String { point.id ?? PersonBrief.Point.id(of: point.text) }

    public func detail(of point: PersonBrief.Point) -> PointDetail? { readPoints[Self.id(of: point)] }

    public var headlineDetail: PointDetail? { read.flatMap { readPoints[PersonBrief.Point.id(of: $0.headline)] } }

    /// A dial with a dot: the others say only "not known yet".
    public var knownDials: [PersonaDial] { dials.filter { $0.person != nil } }
}

extension PersonPulse {
    /// A fact under the week bars: "Each week" over "your usual rhythm".
    public struct Fact: Equatable, Sendable {
        public var value: String
        public var label: String

        public init(_ value: String, _ label: String) {
            self.value = value
            self.label = label
        }
    }

    /// The facts under the bars, each only when it is known: the usual rhythm, the longest gap of the last 12
    /// months with its month, and when the two first met. One wording for the page, the PDF, and `read_person`.
    /// A gap says something only beside a rhythm: with too few meetings for one, the time between two is no gap.
    public func facts(calendar: Calendar = .current) -> [Fact] {
        var style = Date.FormatStyle()
        style.timeZone = calendar.timeZone
        var out: [Fact] = []
        if let rhythm { out.append(Fact(rhythm, "your usual rhythm")) }
        if rhythm != nil, let gap = longestGap { out.append(Fact(gap.words, "longest gap, in \(gap.month.formatted(style.month(.wide)))")) }
        if let firstMet { out.append(Fact(firstMet.formatted(style.month(.abbreviated).year()), "first met")) }
        return out
    }

    /// The month's short name under the first week that starts in it: (the bar's index, "Sep").
    public func monthLabels(calendar: Calendar = .current) -> [(index: Int, text: String)] {
        var style = Date.FormatStyle()
        style.timeZone = calendar.timeZone
        var out: [(index: Int, text: String)] = []
        var before: Int?
        for (index, start) in weekStarts.enumerated() {
            let month = calendar.component(.month, from: start)
            if month != before { out.append((index, start.formatted(style.month(.abbreviated)))) }
            before = month
        }
        return out
    }
}
