import CryptoKit
import Foundation

/// One file for each person id in `~/Mossad/Coach/people/`. One changed person writes one small file, and one
/// damaged file costs one person: it is moved aside and not replaced. A file from a later build is read and never
/// saved over. Never in `people.json`, a call's record, or the Markdown note.
public struct PersonaStore: Sendable {
    public let directory: URL
    /// A reader that changes nothing (Chat in other AI apps): a file that does not decode is left where it is.
    public let readOnly: Bool

    public init(directory: URL, readOnly: Bool = false) {
        self.directory = directory
        self.readOnly = readOnly
    }
    public init(paths: Paths) { self.init(directory: paths.coach.appendingPathComponent("people")) }

    public struct NewerFile: Error, CustomStringConvertible {
        public let person: String
        public var description: String { "The persona file of \(person) is from a later build; it is left as it is." }
    }

    private static let changes = NSLock()

    /// One change of a file at a time in this process. The runner's saves and the owner's hand (a rename,
    /// "Not right", a Delete) each read a file, change it, and write it whole: side by side, one would undo the other.
    static func changing<T>(_ body: () throws -> T) rethrows -> T {
        changes.lock()
        defer { changes.unlock() }
        return try body()
    }

    func url(_ person: String) -> URL {
        // An id is a UUID; anything else is kept to letters, digits, and dashes so a file name cannot leave the folder.
        let safe = String(person.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init))
        return directory.appendingPathComponent("\(safe).json")
    }

    /// The person's file, or nil when there is none. A file that does not decode is moved aside and throws.
    public func load(_ person: String) throws -> Persona? {
        if readOnly {
            guard let data = try? Data(contentsOf: url(person)) else { return nil }
            return try JSONDecoder.coach.decode(Persona.self, from: data)
        }
        return try StoredFile.load(Persona.self, from: url(person), decoder: .coach, recovery: .local)
    }

    /// Whether this build may write the person's file: not a file of a later build. A step asks before a request
    /// whose answer it could not save.
    public func canSave(_ person: String) -> Bool {
        guard let data = try? Data(contentsOf: url(person)), let version = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int else { return true }
        return version <= Persona.currentVersion
    }

    /// Writes the file, unless the file on disk is from a later build.
    public func save(_ persona: Persona) throws {
        guard canSave(persona.person) else { throw NewerFile(person: persona.person) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var p = persona
        p.version = min(p.version, Persona.currentVersion)
        try JSONEncoder.coach.encode(p).write(to: url(persona.person), options: .atomic)
    }

    public func delete(_ person: String) {
        try? FileManager.default.removeItem(at: url(person))
    }

    /// The ids with a file.
    public func people() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.contains(".unreadable") && !$0.lastPathComponent.hasPrefix("_") }
            .map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// Each file that reads. One that does not is left out, and the others stay.
    public func all() -> [Persona] { people().compactMap { try? load($0) } }

    /// The persona of a person now: their own file and the file of each record they took in, as one. The files of a
    /// merged record stay, so an undo of the merge separates them again.
    public func persona(of id: String, saved: CoachPeople) -> Persona? {
        let ids = saved.isEmpty ? [id] : saved.ids(of: id)
        let files = ids.compactMap { (try? load($0)) ?? nil }
        guard !files.isEmpty else { return nil }
        var out = Persona(person: saved.isEmpty ? id : saved.canonical(id), updated: files.map(\.updated).max() ?? .distantPast)
        // Evidence of one moment in two files counts once.
        var seen: Set<String> = []
        for f in files {
            for e in f.evidence where seen.insert("\(e.pointer.callID)|\(e.pointer.at)|\(e.dimension)|\(e.value)").inserted { out.evidence.append(e) }
        }
        out.evidence.sort { ($0.date, $0.pointer.at) < ($1.date, $1.pointer.at) }
        // The texts are by trait id, which holds the person's id: under the id of now.
        for f in files {
            for (key, text) in f.texts {
                let parts = key.split(separator: "|", omittingEmptySubsequences: false)
                let newKey = ([out.person] + parts.dropFirst().map(String.init)).joined(separator: "|")
                if out.texts[newKey] == nil || f.person == out.person { out.texts[newKey] = text }
            }
        }
        // One archetype: the person's own, else the newest of the records they took in, by the id of now.
        let own = files.first { $0.person == out.person }?.archetype
        out.archetype = (own ?? files.compactMap(\.archetype).max { $0.written < $1.written })?.rekeyed(to: out.person)
        // One portrait, by the same rule. Its moments are pointers to lines, with no person id.
        out.portrait = files.first { $0.person == out.person }?.portrait ?? files.compactMap(\.portrait).max { $0.written < $1.written }
        return out
    }

    // MARK: The owner's hand on an archetype

    /// "Not right" on the archetype card: the name is refused and the next run asks for another one
    /// (`PersonaArchetype.refuse`). False when the person has none that shows.
    @discardableResult
    public func refuseArchetype(of id: String, saved: CoachPeople, now: Date = Date()) throws -> Bool {
        try changeArchetype(of: id, saved: saved) { $0.refuse(now: now) }
    }

    /// "Rename…" in the card's menu: the owner's name stays for good (`PersonaArchetype.rename`). False for an
    /// empty name and when the person has none that shows.
    @discardableResult
    public func renameArchetype(of id: String, to name: String, saved: CoachPeople, now: Date = Date()) throws -> Bool {
        try changeArchetype(of: id, saved: saved) { $0.rename(to: name, now: now) }
    }

    /// Reads the archetype as the pages do (a merged record's too) and saves the change in the person's own file.
    /// `updated` stays: it dates the evidence and the sentences, which the copy for the phone carries.
    private func changeArchetype(of id: String, saved: CoachPeople, _ change: (inout PersonaArchetype) -> Bool) throws -> Bool {
        let id = saved.isEmpty ? id : saved.canonical(id)
        return try Self.changing {
            guard var archetype = persona(of: id, saved: saved)?.archetype, change(&archetype) else { return false }
            var own = (try load(id)) ?? Persona(person: id, updated: .distantPast)
            own.archetype = archetype
            try save(own)
            return true
        }
    }

    /// A deleted meeting: its evidence goes from each file, with its moments in each portrait, and the ledger
    /// forgets it. A portrait that only loses a proof keeps the file's date: that dates the evidence.
    @discardableResult
    public func forget(callID: String, at date: Date = Date()) -> Int {
        var changed = 0
        Self.changing {
            for var p in all() {
                let hadEvidence = p.calls.contains(callID)
                if hadEvidence { p.replace(callID: callID, with: [], at: date) }
                let hadMoments = p.portrait?.forget(callID: callID) ?? false
                if hadEvidence || hadMoments, (try? save(p)) != nil { changed += 1 }
            }
        }
        var ledger = PersonaLedger.load(from: directory)
        if ledger.calls.removeValue(forKey: callID) != nil { ledger.save(to: directory) }
        return changed
    }
}

/// The calls the persona step has read, each with its stamp, and when each person's sentences were last written.
/// The stamp is the prompt version and a hash of the call's speaker names, person ids, and lines: a voice that
/// gets a name, a name that is corrected, and "Transcribe again" all change it, and the call is read again.
public struct PersonaLedger: Codable, Equatable, Sendable {
    static let fileName = "_ledger.json"
    /// A call that fails this many times (not a reply in the wrong shape) is left out, so it cannot stop each run.
    static let maxFailures = 3

    public var calls: [String: String] = [:]
    public var written: [String: Date] = [:]
    public var failures: [String: Int] = [:]
    /// When each person's archetype was last asked for, by person id: the same gap as the sentences, apart from them.
    public var archetypes: [String: Date] = [:]

    public init() {}

    enum CodingKeys: String, CodingKey { case calls, written, failures, archetypes }

    /// A ledger of an earlier build (a number for each call) reads as empty calls: each call is read again once.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        calls = (try? c.decodeIfPresent([String: String].self, forKey: .calls)) ?? [:]
        written = (try? c.decodeIfPresent([String: Date].self, forKey: .written)) ?? [:]
        failures = (try? c.decodeIfPresent([String: Int].self, forKey: .failures)) ?? [:]
        archetypes = (try? c.decodeIfPresent([String: Date].self, forKey: .archetypes)) ?? [:]
    }

    public static func load(from dir: URL) -> PersonaLedger {
        (try? Data(contentsOf: dir.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.coach.decode(PersonaLedger.self, from: $0) } ?? PersonaLedger()
    }

    public func save(to dir: URL) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try JSONEncoder.coach.encode(self).write(to: dir.appendingPathComponent(Self.fileName), options: .atomic)
        } catch {
            Log.error("The persona ledger could not be saved: \(error)")
        }
    }

    /// "v<prompt>|<hash>": the prompt version, who spoke each line (the owner, a person id on a sure match, or
    /// nobody saved), and the lines. A voice that gets a name, a voice named as someone else, and "Transcribe again"
    /// change it. A rename of a person or of the owner does not: the ids stay.
    public static func stamp(_ r: CallRecord, saved: CoachPeople, owner: String) -> String {
        let mine = PersonaExtractor.ownerKeys(r, owner: owner)
        var who: [String: String] = [:]
        for key in Set(r.utterances.map(\.speakerKey)).union(r.speakerNames.keys) {
            if mine.contains(key) { who[key] = "owner"; continue }
            if let id = r.speakerPeople?[key], saved.knows(id) { who[key] = saved.canonical(id); continue }
            who[key] = r.speakerNames[key].flatMap { saved.id(of: $0) }.map(saved.canonical) ?? "-"
        }
        var text = ""
        for u in r.utterances { text += "\(who[u.speakerKey] ?? "-")|\(u.start)|\(u.text)\n" }
        let hash = SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "v\(PersonaExtractor.promptVersion)|\(hash)"
    }

    /// Read with this prompt, as the call is now.
    public func isRead(_ r: CallRecord, saved: CoachPeople, owner: String) -> Bool { calls[r.id] == Self.stamp(r, saved: saved, owner: owner) }

    /// Read once, maybe as it was before a change.
    public func wasRead(_ id: String) -> Bool { calls[id] != nil }

    /// Due again and read before: an older call, on the budget of older calls, never a new one.
    public mutating func markDue(_ ids: Set<String>) {
        for id in ids { calls[id] = "" }
    }

    public mutating func markRead(_ r: CallRecord, saved: CoachPeople, owner: String) {
        calls[r.id] = Self.stamp(r, saved: saved, owner: owner)
        failures[r.id] = nil
    }
}
