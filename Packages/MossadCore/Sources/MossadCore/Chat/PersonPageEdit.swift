import Foundation

/// A click of the owner on the person page. The page shows it at once, by the rule of the store that saves it; the
/// page made again from the files then takes its place.
public enum PersonPageEdit: Equatable, Sendable {
    /// "Ask about" became a point for the person: it asks no more.
    case askedAbout(String)
    /// A line of small talk the owner deleted, by the fact's id.
    case deletedFact(String)
    /// "Not right" on the headline or a point of the read, by its id.
    case notRight(point: String)
    /// "Not right" on the archetype.
    case archetypeRefused
    /// "Rename…": the owner's own name for the archetype.
    case archetypeRenamed(String)
}

extension PersonPageData {
    /// The page after a click. An edit that names nothing of the page changes nothing.
    public func applying(_ edit: PersonPageEdit, now: Date) -> PersonPageData {
        var page = self
        switch edit {
        case .askedAbout(let id):
            page.askAbout.removeAll { $0.id == id }
        case .deletedFact(let id):
            page.smallTalk.removeAll { $0.id == id }
            page.askAbout.removeAll { $0.id == id }
        case .notRight(let id):
            guard let read else { return self }
            // The coach's memory has the one rule of what goes with a point.
            var memory = CoachProfile()
            memory.setBrief(read, for: name)
            guard memory.notRight(point: id, of: name, now: now), let left = memory.note(on: name)?.value.brief else { return self }
            guard left.shows(ofOwner: isOwner) else {
                page.read = nil
                page.readPoints = [:]
                return page
            }
            page.read = left
            let kept = Set([PersonBrief.Point.id(of: left.headline)] + left.sections.flatMap(\.points).map(Self.id(of:)))
            page.readPoints = readPoints.filter { kept.contains($0.key) }
        case .archetypeRefused:
            guard archetype != nil else { return self }
            page.archetype = nil
            page.archetypeChips = []
            page.archetypeCalls = nil
        case .archetypeRenamed(let name):
            guard var renamed = archetype, renamed.rename(to: name, now: now) else { return self }
            page.archetype = renamed
        }
        return page
    }
}

/// A made-up page in a file, for a preview: the page and the day it was made for.
struct PersonPageSample: Codable {
    var made: Date
    var page: PersonPageData
}

extension PersonPageData {
    /// The file of a made-up page.
    public static func sampleFile(_ page: PersonPageData, made: Date) throws -> Data {
        try JSONEncoder.coach.encode(PersonPageSample(made: made, page: page))
    }

    /// A made-up page from its file. Every date moves by the whole weeks from the file's day to `now` (back, for a
    /// file made for a later day), so the page reads as of today, nothing in it is still to come, and a week still
    /// starts on its day. Nil for a file that does not read.
    public static func sample(_ data: Data, now: Date) -> PersonPageData? {
        struct Made: Decodable { var made: Date }
        guard let made = (try? JSONDecoder.coach.decode(Made.self, from: data))?.made else { return nil }
        let week: TimeInterval = 7 * 86_400
        let shift = (now.timeIntervalSince(made) / week).rounded(.down) * week
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = ISO8601DateFormatter().date(from: text) else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "not a date"))
            }
            return date.addingTimeInterval(shift)
        }
        return (try? decoder.decode(PersonPageSample.self, from: data))?.page
    }
}
