import Foundation

/// What the People model says of a person from that person's finished read, beside the archetype's words: where
/// the person is on each Style dial, up to three short chips, and the moments of the read that each one stands
/// on. Kept in the person's persona file. The owner's file holds the dials alone, from the owner's own lines.
/// A moment is a pointer to a line, never its words.
public struct PersonaPortrait: Codable, Equatable, Sendable {
    /// One of five places on a dial's track.
    public enum Place: String, Codable, CaseIterable, Sendable {
        case left, leansLeft, middle, leansRight, right

        /// 0 is the left end, 1 the right end, as `PersonaDial.person`.
        public var at: Double {
            switch self {
            case .left: PersonaDials.endInset
            case .leansLeft: 0.31
            case .middle: 0.5
            case .leansRight: 0.69
            case .right: 1 - PersonaDials.endInset
            }
        }

        public var side: PersonaDial.Side? {
            switch self {
            case .left, .leansLeft: .left
            case .middle: nil
            case .leansRight, .right: .right
            }
        }

        /// A place as a model writes it: "leansLeft", "leans_left", "Leans left". Nil for anything else, "unknown" too.
        public static func read(_ raw: String) -> Place? {
            let plain = raw.lowercased().filter(\.isLetter)
            return allCases.first { $0.rawValue.lowercased() == plain }
        }
    }

    public struct Dial: Codable, Equatable, Sendable {
        /// The dimension's raw value, one of `PersonaDials.specs`.
        public var dimension: String
        public var place: Place
        public var moments: [PersonaPointer]
        /// The ids of the read's points that show the place (`PersonBrief.pointIDs`). Nil in a file of before the
        /// ids, and for the owner's dials, which stand on the owner's lines.
        public var points: [String]?

        public init(dimension: String, place: Place, moments: [PersonaPointer] = [], points: [String]? = nil) {
            self.dimension = dimension
            self.place = place
            self.moments = Array(moments.prefix(PersonaPortrait.maxMoments))
            self.points = points
        }

        enum CodingKeys: String, CodingKey { case dimension, place, moments, points }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(dimension: try c.decode(String.self, forKey: .dimension), place: try c.decode(Place.self, forKey: .place),
                      moments: (try? c.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: .moments))?.values ?? [],
                      points: try? c.decodeIfPresent([String].self, forKey: .points))
        }
    }

    public struct Chip: Codable, Equatable, Sendable {
        /// "Asks for the number": 4 words at most, by the prompt.
        public var words: String
        public var moments: [PersonaPointer]
        /// The id of the read's point that shows it. Nil in a file of before the ids.
        public var points: [String]?

        public init(words: String, moments: [PersonaPointer] = [], points: [String]? = nil) {
            self.words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            self.moments = Array(moments.prefix(PersonaPortrait.maxMoments))
            self.points = points
        }

        enum CodingKeys: String, CodingKey { case words, moments, points }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(words: try c.decode(String.self, forKey: .words),
                      moments: (try? c.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: .moments))?.values ?? [],
                      points: try? c.decodeIfPresent([String].self, forKey: .points))
        }
    }

    public static let maxMoments = 3
    public static let maxChips = 3
    public static let chipWords = 4

    /// At most one for each dimension of `PersonaDials.specs`.
    public var dials: [Dial]
    public var chips: [Chip]
    /// The moments of the archetype's two tiles.
    public var superpowerMoments: [PersonaPointer]
    public var kryptoniteMoments: [PersonaPointer]
    /// The id of the read's point that each tile stands on. Nil in a file of before the ids, and for a tile whose
    /// answer named no point.
    public var superpowerPoints: [String]?
    public var kryptonitePoints: [String]?
    /// The calls of the read it was made from. The owner's: the written calls then.
    public var calls: Int
    /// `PersonBrief.updated` of the read it was made from: another date means the read was written again.
    public var readUpdated: Date
    public var written: Date

    public init(dials: [Dial], chips: [Chip] = [], superpowerMoments: [PersonaPointer] = [], kryptoniteMoments: [PersonaPointer] = [],
                superpowerPoints: [String]? = nil, kryptonitePoints: [String]? = nil, calls: Int, readUpdated: Date, written: Date) {
        let known = Set(PersonaDials.specs.map(\.dimension.rawValue))
        var seen: Set<String> = []
        self.dials = dials.filter { known.contains($0.dimension) && seen.insert($0.dimension).inserted }
        self.chips = Array(chips.filter { !$0.words.isEmpty }.prefix(Self.maxChips))
        self.superpowerMoments = Array(superpowerMoments.prefix(Self.maxMoments))
        self.kryptoniteMoments = Array(kryptoniteMoments.prefix(Self.maxMoments))
        self.superpowerPoints = superpowerPoints
        self.kryptonitePoints = kryptonitePoints
        self.calls = calls
        self.readUpdated = readUpdated
        self.written = written
    }

    enum CodingKeys: String, CodingKey { case dials, chips, superpowerMoments, kryptoniteMoments, superpowerPoints, kryptonitePoints, calls, readUpdated, written }

    /// One entry of a later shape is left out; the rest stays.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func moments(_ key: CodingKeys) -> [PersonaPointer] { (try? c.decodeIfPresent(LossyArray<PersonaPointer>.self, forKey: key))?.values ?? [] }
        let written = (try? c.decodeIfPresent(Date.self, forKey: .written)) ?? .distantPast
        self.init(dials: (try? c.decodeIfPresent(LossyArray<Dial>.self, forKey: .dials))?.values ?? [],
                  chips: (try? c.decodeIfPresent(LossyArray<Chip>.self, forKey: .chips))?.values ?? [],
                  superpowerMoments: moments(.superpowerMoments), kryptoniteMoments: moments(.kryptoniteMoments),
                  superpowerPoints: try? c.decodeIfPresent([String].self, forKey: .superpowerPoints),
                  kryptonitePoints: try? c.decodeIfPresent([String].self, forKey: .kryptonitePoints),
                  calls: (try? c.decodeIfPresent(Int.self, forKey: .calls)) ?? 0,
                  readUpdated: (try? c.decodeIfPresent(Date.self, forKey: .readUpdated)) ?? .distantPast, written: written)
    }

    public func dial(_ dimension: String) -> Dial? { dials.first { $0.dimension == dimension } }

    // MARK: The points of the read that an item stands on

    /// Whether what stands on these points is gone: the ids are known, and none of them is a point of the read now
    /// (the owner's "Not right" took each of them out). Ids that are not known say nothing.
    static func isGone(_ ids: [String]?, read: Set<String>) -> Bool {
        guard let ids, !ids.isEmpty else { return false }
        return !ids.contains(where: read.contains)
    }

    public func superpowerGone(read: Set<String>) -> Bool { Self.isGone(superpowerPoints, read: read) }
    public func kryptoniteGone(read: Set<String>) -> Bool { Self.isGone(kryptonitePoints, read: read) }

    /// A dial, a chip, or a tile stands on points that all left the read: the portrait is due again.
    /// `read`: `PersonBrief.pointIDs` of the read as it is now.
    public func isStale(read: Set<String>) -> Bool {
        dials.contains { Self.isGone($0.points, read: read) } || chips.contains { Self.isGone($0.points, read: read) }
            || superpowerGone(read: read) || kryptoniteGone(read: read)
    }

    /// What a page shows of the portrait with the read as it is now: no dial and no chip whose points are all gone,
    /// and no proof of a tile whose point is gone. The tile's words are the archetype's: the page empties them.
    public func standing(on read: Set<String>) -> PersonaPortrait {
        var out = self
        out.dials.removeAll { Self.isGone($0.points, read: read) }
        out.chips.removeAll { Self.isGone($0.points, read: read) }
        if superpowerGone(read: read) { out.superpowerMoments = [] }
        if kryptoniteGone(read: read) { out.kryptoniteMoments = [] }
        return out
    }

    /// A meeting that goes takes its moments: what stood on them stays, with a proof fewer. False when it had none.
    @discardableResult
    public mutating func forget(callID: String) -> Bool {
        let before = self
        for i in dials.indices { dials[i].moments.removeAll { $0.callID == callID } }
        for i in chips.indices { chips[i].moments.removeAll { $0.callID == callID } }
        superpowerMoments.removeAll { $0.callID == callID }
        kryptoniteMoments.removeAll { $0.callID == callID }
        return self != before
    }
}

extension PersonBrief {
    /// The ids of the read's points as it is now: the headline's, and each point's own (`PersonPageData.id(of:)`).
    /// The owner's "Not right" on a point takes its id out.
    public var pointIDs: Set<String> {
        var out = Set(sections.flatMap(\.points).map { $0.id ?? Point.id(of: $0.text) })
        if headline.nonBlank != nil { out.insert(Point.id(of: headline)) }
        return out
    }
}
