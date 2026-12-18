import Foundation

/// The calls the small talk step has read, each with its stamp, when the step first ran, and what the step spent on
/// the calls that are not new. `<data root>/Coach/smalltalk/ledger.json`.
public struct SmallTalkLedger: Codable, Equatable, Sendable {
    static let fileName = "ledger.json"
    /// A call that fails this many times (not a reply in the wrong shape) is left out, so it cannot stop each run.
    static let maxFailures = 3

    public struct Spend: Codable, Equatable, Sendable {
        public var date: Date
        public var dollars: Double
    }

    /// When the step first ran. Calls from then on are its own; of the calls before, only the last 90 days are read.
    public var since: Date?
    public var calls: [String: String] = [:]
    public var failures: [String: Int] = [:]
    /// Dollars spent on the calls from before `since`, for good: their cap is one sum for all of them.
    public var olderSpent: Double = 0
    /// Dollars spent on calls from `since` on that were read late or again, with their dates: their cap is for 30 days.
    public var lateSpends: [Spend] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case since, calls, failures, olderSpent, lateSpends }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        since = try? c.decodeIfPresent(Date.self, forKey: .since)
        calls = (try? c.decodeIfPresent([String: String].self, forKey: .calls)) ?? [:]
        failures = (try? c.decodeIfPresent([String: Int].self, forKey: .failures)) ?? [:]
        olderSpent = (try? c.decodeIfPresent(Double.self, forKey: .olderSpent)) ?? 0
        lateSpends = (try? c.decodeIfPresent([Spend].self, forKey: .lateSpends)) ?? []
    }

    public static func load(from dir: URL) -> SmallTalkLedger {
        (try? Data(contentsOf: dir.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.coach.decode(SmallTalkLedger.self, from: $0) } ?? SmallTalkLedger()
    }

    public func save(to dir: URL) {
        do {
            try SmallTalkStore(directory: dir).secureDirectory()
            let url = dir.appendingPathComponent(Self.fileName)
            try JSONEncoder.coach.encode(self).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.error("The small talk ledger could not be saved: \(error)")
        }
    }

    /// "v<prompt>|<hash>": this step's prompt version and the persona step's hash of the call (who spoke each line,
    /// by id, and the lines). A voice that gets a name, a voice named as someone else, and "Transcribe again" change
    /// it; a rename does not, and neither does a new prompt of the persona step.
    public static func stamp(_ r: CallRecord, saved: CoachPeople, owner: String) -> String {
        let persona = PersonaLedger.stamp(r, saved: saved, owner: owner)
        // The persona stamp starts with its own prompt version, which must not make this step read a call again.
        let hash = persona.firstIndex(of: "|").map { String(persona[persona.index(after: $0)...]) } ?? persona
        return "v\(SmallTalkExtractor.promptVersion)|\(hash)"
    }

    /// Read with this prompt, as the call is now.
    public func isRead(_ r: CallRecord, saved: CoachPeople, owner: String) -> Bool { calls[r.id] == Self.stamp(r, saved: saved, owner: owner) }

    /// Read once, maybe as it was before a change.
    public func wasRead(_ id: String) -> Bool { calls[id] != nil }

    public mutating func markRead(_ r: CallRecord, saved: CoachPeople, owner: String) {
        calls[r.id] = Self.stamp(r, saved: saved, owner: owner)
        failures[r.id] = nil
    }

    /// Due again: for the calls of a person whose "Keep a read" is on again.
    public mutating func markDue(_ ids: Set<String>) {
        for id in ids { calls[id] = "" }
    }

    /// What the late calls cost in the last 30 days.
    public func lateSpent(now: Date) -> Double {
        lateSpends.filter { now.timeIntervalSince($0.date) < SmallTalkRunner.windowDays * 86_400 }.reduce(0) { $0 + $1.dollars }
    }
}
