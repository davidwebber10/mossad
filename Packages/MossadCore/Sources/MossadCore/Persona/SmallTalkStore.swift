import Foundation

/// One file for each person id in `<data root>/Coach/smalltalk/`, apart from `Coach/people`, so that no reader of the
/// persona files ever reads one. The folder and its files are the owner's alone. A file from a later build is read
/// and never saved over; one that does not decode is set aside and not replaced.
public struct SmallTalkStore: Sendable {
    public let directory: URL

    /// One change of the files at a time in this process: the step saves while the owner may delete a line.
    private static let lock = NSRecursiveLock()

    public init(directory: URL) { self.directory = directory }
    public init(paths: Paths) { self.init(directory: paths.coach.appendingPathComponent("smalltalk")) }

    public struct NewerFile: Error, CustomStringConvertible {
        public var description: String { "A small talk file is from a later build; it is left as it is." }
    }

    /// An id is a UUID; anything else is kept to letters, digits, and dashes so a file name cannot leave the folder.
    private func safe(_ person: String) -> String {
        String(person.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init))
    }

    func url(_ person: String) -> URL { directory.appendingPathComponent("\(safe(person)).json") }

    /// The person's file, or nil when there is none. A file that does not decode is moved aside and throws.
    public func load(_ person: String) throws -> SmallTalkFile? {
        try StoredFile.load(SmallTalkFile.self, from: url(person), decoder: .coach)
    }

    /// The person's file as it is, or nil: nothing is moved aside.
    func peek(_ person: String) -> SmallTalkFile? {
        (try? Data(contentsOf: url(person))).flatMap { try? JSONDecoder.coach.decode(SmallTalkFile.self, from: $0) }
    }

    /// Writes the file, unless the file on disk is from a later build. A file with no fact and no mark is removed.
    public func save(_ file: SmallTalkFile) throws {
        let target = url(file.person)
        if let data = try? Data(contentsOf: target), let version = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int,
           version > SmallTalkFile.currentVersion {
            throw NewerFile()
        }
        guard !file.facts.isEmpty || !file.deleted.isEmpty else {
            try? FileManager.default.removeItem(at: target)
            return
        }
        try secureDirectory()
        var f = file
        f.version = SmallTalkFile.currentVersion
        try JSONEncoder.coach.encode(f).write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    /// The folder is the owner's alone, so the temporary file of an atomic write is never readable by others.
    func secureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// The person's file for a change, empty when there is none. Nil when it must be left alone: a later build's, or
    /// one that does not decode and could not be set aside.
    private func editable(_ person: String) -> SmallTalkFile? {
        do {
            guard let file = try load(person) else { return SmallTalkFile(person: person) }
            return file.isNewer ? nil : file
        } catch {
            return FileManager.default.fileExists(atPath: url(person).path) ? nil : SmallTalkFile(person: person)
        }
    }

    /// Each file that reads, with the ones of a later build.
    private func files() -> [SmallTalkFile] { people().compactMap { try? load($0) } }

    /// The lines the owner deleted, in every file: a line is deleted whoever it belongs to now.
    private func marks() -> [PersonaPointer] { files().flatMap(\.deleted) }

    /// New facts by the rules of `SmallTalkRules.merge`, each into its person's file. Returns the people whose file
    /// was left as it is.
    @discardableResult
    public func add(_ new: [SmallTalkFact]) throws -> Set<String> {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let marks = marks()
        var left: Set<String> = []
        for (person, facts) in Dictionary(grouping: new, by: \.person).sorted(by: { $0.key < $1.key }) {
            guard var file = editable(person) else { left.insert(person); continue }
            file.facts = SmallTalkRules.merge(existing: file.facts, new: facts, deleted: marks)
            try save(file)
        }
        return left
    }

    /// A call read again: the facts it gave before and gives no more go from each file, then its facts of now come
    /// in. Returns the people whose file was left as it is.
    @discardableResult
    public func replace(callID: String, with new: [SmallTalkFact]) throws -> Set<String> {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let marks = marks()
        let byPerson = Dictionary(grouping: new.filter { $0.callID == callID }, by: \.person)
        var left: Set<String> = []
        for person in Set(people()).union(byPerson.keys).sorted() {
            let facts = byPerson[person] ?? []
            guard var file = editable(person) else {
                if !facts.isEmpty || ((try? load(person)) ?? nil)?.facts.contains(where: { $0.callID == callID }) == true { left.insert(person) }
                continue
            }
            let before = file
            let pointers = Set(facts.map(\.pointer))
            file.facts.removeAll { $0.callID == callID && !pointers.contains($0.pointer) }
            file.facts = SmallTalkRules.merge(existing: file.facts, new: facts, deleted: marks)
            if file != before { try save(file) }
        }
        return left
    }

    /// Changes the one fact with this id, in the file that holds it. False when no file has it.
    private func change(factID: String, _ body: (inout SmallTalkFile, SmallTalkFact) -> Void) throws -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        for person in people() {
            guard var file = try load(person), let fact = file.facts.first(where: { $0.id == factID }) else { continue }
            guard !file.isNewer else { throw NewerFile() }
            body(&file, fact)
            try save(file)
            return true
        }
        return false
    }

    /// The owner deleted one line: the fact goes and its line is marked, so it never comes back. False when no file
    /// has it.
    @discardableResult
    public func delete(factID: String) throws -> Bool {
        try change(factID: factID) { file, fact in
            file.facts.removeAll { $0.id == factID }
            if !file.deleted.contains(fact.pointer) { file.deleted.append(fact.pointer) }
        }
    }

    /// The owner made a point of the fact ("Ask about the trip to Italy"): it asks no more. False when no file has it.
    @discardableResult
    public func markAsked(factID: String, at date: Date = Date()) throws -> Bool {
        try change(factID: factID) { file, _ in
            for i in file.facts.indices where file.facts[i].id == factID { file.facts[i].asked = date }
        }
    }

    /// A meeting deleted or moved: its facts and its marks go from each file, and the ledger forgets it. It can run
    /// twice. A file that does not read or is from a later build is left.
    public func forget(callID: String) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        for person in people() {
            guard var file = try? load(person), !file.isNewer else { continue }
            let before = file
            file.facts.removeAll { $0.callID == callID || $0.pointer.callID == callID }
            file.deleted.removeAll { $0.callID == callID }
            if file != before { try? save(file) }
        }
        var ledger = SmallTalkLedger.load(from: directory)
        let read = ledger.calls.removeValue(forKey: callID) != nil
        let failed = ledger.failures.removeValue(forKey: callID) != nil
        if read || failed { ledger.save(to: directory) }
    }

    /// The person was deleted, or the owner keeps no read on them: their file goes, with its marks and each copy of
    /// it that was set aside.
    public func delete(person: String) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        try? FileManager.default.removeItem(at: url(person))
        let aside = "\(safe(person)).unreadable-"
        for file in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent.hasPrefix(aside) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The ids with a file.
    /// Removes each file of an id that is no live person: a person who was deleted, or an id that the people store
    /// does not have. The file of a record that a live person took in stays. `people`: the people file as it reads
    /// now; with none, or an empty one, nothing is known and nothing goes. The count of files removed.
    @discardableResult
    public func removeOrphans(people: [Person]?) -> Int {
        guard let people, !people.isEmpty else { return 0 }
        let saved = CoachPeople(people: people)
        let gone = self.people().filter { !saved.isLive($0) }
        gone.forEach(delete(person:))
        return gone.count
    }

    public func people() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && !StoredFile.isQuarantined($0) && $0.lastPathComponent != SmallTalkLedger.fileName }
            .map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// A person's facts, newest first: their own file and the file of each record they took in, as one list with one
    /// fact for a subject. None for a person the owner keeps no read on. A file that does not read gives none, and
    /// with `readOnly` it also stays where it is: a reader that only shows the facts moves nothing aside.
    public func facts(of person: String, saved: CoachPeople = .none, readOnly: Bool = false) -> [SmallTalkFact] {
        let now = saved.isEmpty ? person : saved.canonical(person)
        guard !saved.notProfiled.contains(now) else { return [] }
        let files = (saved.isEmpty ? [person] : saved.ids(of: person)).compactMap { readOnly ? peek($0) : (try? load($0)) ?? nil }
        // Under the person of now, so a subject in two files is one; the id stays, so a delete finds its file.
        let all = files.flatMap(\.facts).map { f -> SmallTalkFact in
            var f = f
            f.person = now
            return f
        }
        return SmallTalkRules.merge(existing: [], new: all, deleted: files.flatMap(\.deleted))
    }
}
