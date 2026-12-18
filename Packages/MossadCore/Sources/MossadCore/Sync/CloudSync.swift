import Foundation

/// Sync between the Mac and the iPhone through a record store: iCloud's private database, or the owner's own
/// server. The Mac pushes finished meetings and the coach's memory; the phone pulls them into its own copy of
/// the folder layout, so the same readers work on both. Chats, review notes, the memory, and commitments go
/// both ways; room recordings go from the phone to the Mac.
public actor CloudSync {
    static let meetingType = "Meeting"
    static let profileType = "CoachProfile"
    static let profileName = "coach-profile"
    static let chatType = "Chat"
    static let notesType = "CoachNotes"
    static let commitmentsType = "Commitments"
    /// The people, from the Mac to the phone. An older phone does not know the type and leaves it.
    static let peopleType = "People"
    static let personasType = "Personas"
    /// The owner's points for next time, both ways. Only through the owner's server: an iCloud store needs the type
    /// in its production schema first.
    static let nextTimeType = "NextTime"
    /// The parts of the digest for the server's MCP (`ServerDigest`); no device reads them back.
    static let digestType = "Digest"
    static let recordingType = "Recording"
    /// Assets make big requests, so stay well under CloudKit's 400 changes a request.
    static let batch = 50

    private let store: any RecordStore
    private let paths: Paths
    private let now: @Sendable () -> Date
    private var prepared = false
    /// The meetings that left this profile and whose removal still runs (`MoveOut.syncHeld`): the app and the worker
    /// give it, so the sync reads no ledger itself. Empty with no move.
    private let leaving: @Sendable () -> Set<String>

    public init(paths: Paths, store: any RecordStore, now: @escaping @Sendable () -> Date = Date.init,
                leaving: @escaping @Sendable () -> Set<String>) {
        self.paths = paths
        self.store = store
        self.now = now
        self.leaving = leaving
    }

    /// iCloud, as before. Only where no meeting can leave (no profile's own `Moves`).
    public init(paths: Paths) {
        self.init(paths: paths, store: CloudKitStore(), leaving: { [] })
    }

    private func prepare() async throws {
        guard !prepared else { return }
        try await store.prepare()
        prepared = true
    }

    private func loadState() throws -> SyncState { try SyncState.load(from: paths.sync, fileName: store.stateFileName) }

    /// Loads the state, changes it, and saves it with no await in between. A push and a pull can run at the same
    /// time on this actor; a copy held across a network call would write the other's change away.
    private func update(_ change: (inout SyncState) -> Void) throws {
        var s = try loadState()
        change(&s)
        try s.save(to: paths.sync, fileName: store.stateFileName)
    }

    /// Record names become folder and file names here, so a store that was taken over must not choose them.
    static func isSafeName(_ name: String) -> Bool {
        // A leading dot covers "." (the folder itself) and hidden files.
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("..") && !name.hasSuffix(".") && name.count <= 200
            && name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    /// A chat, a profile, or a meeting whose content cannot be used (it does not decode) is left behind after this
    /// many pulls, so one bad record cannot stop the sync for good. A phone recording is never left by a count; see
    /// `PendingRecording`.
    static let maxRecordFailures = 5

    /// What a failed record means for the next pull.
    enum Failure { case passes, local, content }

    /// - `passes`: the network or a busy server; the same request works later.
    /// - `local`: this device could not write (a full disk, no permission). Nothing is wrong with the record.
    /// - `content`: the record itself cannot be used, or the store no longer has its data.
    static func kind(of error: Error) -> Failure {
        if TransientRetry.isTransient(error) || error is URLError || error is CancellationError { return .passes }
        if case .http(let code, _) = error as? ServerError { return code == 404 || code == 410 ? .content : .passes }
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, (CocoaError.fileWriteUnknown.rawValue...CocoaError.fileWriteVolumeReadOnly.rawValue).contains(e.code) { return .local }
        if e.domain == NSPOSIXErrorDomain, [ENOSPC, EACCES, EPERM, EROFS, EDQUOT, EIO, ENOENT].contains(Int32(e.code)) { return .local }
        // Core Audio's file errors while the track is written: disk full, no permission, locked volume or file.
        if e.domain == NSOSStatusErrorDomain, [-34, -54, -61, -44, -45, -46].contains(e.code) { return .local }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? Error, kind(of: under) == .local { return .local }
        return .content
    }

    static let recordingBackoff: [TimeInterval] = [300, 900, 3600, 3 * 3600, 6 * 3600]
    /// A phone recording is tried for this long after its first failure that was not this Mac's or the network's.
    static let recordingGiveUp: TimeInterval = 7 * 86_400
    /// After this long the owner is told that a recording has not arrived.
    static let recordingTellAfter: TimeInterval = 86_400

    struct MissingAsset: Error, CustomStringConvertible {
        var name: String
        var description: String { "\(name) came without its data" }
    }

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mossad-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func file(_ data: Data, _ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    // MARK: Mac

    /// Uploads new and changed meetings, deletes removed ones, and returns how many changed.
    /// A meeting is deleted in the store only when its folder is gone here (a delete or a merge). One that is
    /// being processed again, or whose record cannot be read, stays; a folder list that fails stops the push.
    @discardableResult
    public func push() async throws -> Int {
        try await prepare()
        let withView = store.wantsMeetingView
        let scan = try ProcessingQueue(paths: paths).scan()
        // A meeting that another profile took in goes from the store now, as if its folder were gone: its removal here
        // can wait on a step for long.
        let leaving = leaving()
        let payloads = scan.records.filter { SyncPayload.isSyncable($0) && !leaving.contains($0.id) }.map {
            SyncPayload(record: $0, coach: CoachReview.load(in: paths.callDirectory($0.id)), view: withView)
        }
        let plan = try loadState().plan(payloads, present: scan.folders.subtracting(leaving))
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }

        var changed = 0
        for chunk in stride(from: 0, to: plan.upload.count, by: Self.batch).map({ Array(plan.upload[$0..<min($0 + Self.batch, plan.upload.count)]) }) {
            let records = try chunk.map { try meetingRecord($0, in: dir) }
            let saved = try await store.save(records)
            try update { state in
                for p in chunk where saved.contains(p.id) { state.uploaded[p.id] = p.hash }
            }
            changed += chunk.filter { saved.contains($0.id) }.count
        }
        if !plan.delete.isEmpty {
            let gone = try await store.delete(plan.delete)
            try update { state in
                for id in gone { state.uploaded[id] = nil }
            }
            changed += gone.count
        }
        return changed
    }

    private func meetingRecord(_ p: SyncPayload, in dir: URL) throws -> StoredRecord {
        var fields: [String: StoredValue] = [
            "title": .string(p.fields.title), "start": .date(p.fields.start), "end": .date(p.fields.end),
            "platform": .string(p.fields.platform), "tags": .strings(p.fields.tags), "status": .string(p.fields.status),
        ]
        if let h = p.fields.headline { fields["headline"] = .string(h) }
        if let k = p.fields.kind { fields["kind"] = .string(k) }
        var files = ["record": try file(p.record, "\(p.id)-record.json", in: dir)]
        if let coach = p.coach { files["coach"] = try file(coach, "\(p.id)-coach.json", in: dir) }
        if let view = p.view { files["view"] = try file(view, "\(p.id)-view.json", in: dir) }
        return StoredRecord(name: p.id, type: Self.meetingType, fields: fields, files: files)
    }

    // MARK: Both devices

    /// Uploads chats, the owner's notes on reviews, and the coach's memory when they changed here, and deletes
    /// the chats that were deleted here. A chat that is only missing (its file does not decode) is never deleted.
    /// `people`: the Mac sends the people too; the phone only reads them.
    @discardableResult
    /// `personas`: the reduced copy of the reads (`SyncedPersonas`), from the Mac, with the people.
    /// `stop`: true stops the upload before its next batch (a call started).
    /// `owner`: the name in Settings, for the rule of what leaves the Mac (`SharedPayload.profile`).
    /// `reads`: whether the reads of people are on, on the Mac: off, no read of another person is sent.
    public func pushShared(people sendPeople: Bool = false, personas: SyncedPersonas? = nil, mirror: Bool = false,
                           stop: @Sendable () -> Bool = { false }, digest: [SharedPayload]? = nil, owner: String? = nil,
                           reads: Bool = true) async throws -> Int {
        try await prepare()
        let chats = ChatStore(directory: paths.chats)
        let records = ProcessingQueue(paths: paths).allRecords()
        // The chats of a call for another profile (marked during its recording or by "Move to") and of a meeting that
        // left: never sent from here, and not deleted either; the removal deletes the files.
        let left = leaving()
        let away = left.union(records.filter { $0.moveTo != nil }.map(\.id))
        var payloads = chats.all().filter { $0.callID.map { !away.contains($0) } ?? true }.map(SharedPayload.chat)
        // As if its folder were gone: the owner's notes on the review of a meeting that left are not sent either.
        for r in records where !left.contains(r.id) {
            if let review = CoachReview.load(in: paths.callDirectory(r.id)), let notes = SharedPayload.notes(callID: r.id, review: review) {
                payloads.append(notes)
            }
        }
        // A file that was set aside is empty here until a pull merged the store's copy: sending it now would
        // replace the good copy on the other device.
        let files = Self.syncedFiles(paths)
        func waiting(_ name: String) -> Bool { files.first { $0.lastPathComponent == name }.map(StoredFile.awaitsMerge) ?? false }
        if !waiting(CoachProfile.fileName), FileManager.default.fileExists(atPath: paths.coach.appendingPathComponent(CoachProfile.fileName).path),
           let profile = try? CoachProfile.load(from: paths.coach) {
            payloads.append(.profile(profile, people: PeopleStore.peek(in: paths.people) ?? [], owner: owner, reads: reads))
        }
        if !waiting(CommitmentBook.fileName), FileManager.default.fileExists(atPath: paths.commitments.appendingPathComponent(CommitmentBook.fileName).path),
           let book = try? CommitmentBook.load(from: paths.commitments) {
            payloads.append(.commitments(book))
        }
        if !waiting(NextTimeBook.fileName), store.wantsMeetingView, FileManager.default.fileExists(atPath: paths.nextTime.appendingPathComponent(NextTimeBook.fileName).path),
           let book = try? NextTimeBook.load(from: paths.nextTime) {
            payloads.append(.nextTime(book))
        }
        // Only a people file that reads: a damaged or newer one is not sent, and the phone keeps the copy it has.
        // Only to the owner's server: an iCloud store needs the record type in its production schema first.
        if sendPeople, store.wantsMeetingView, let people = PeopleStore.peek(in: paths.people), !people.isEmpty,
           let data = try? Data(contentsOf: paths.people.appendingPathComponent(PeopleStore.fileName)),
           (PeopleStore.version(of: data) ?? 1) <= PeopleStore.currentVersion {
            payloads.append(.people(people))
        }
        // The shown traits for the phone's card: a reduced copy, to the owner's server only, like the people.
        if sendPeople, store.wantsMeetingView, let personas {
            payloads.append(.personas(personas))
        }
        // The digest for the server's MCP: to the owner's server only, and only when it was made this time.
        if store.wantsMeetingView, let digest { payloads += digest }
        var deleted = chats.deleted()
        let state = try loadState()
        if mirror {
            // The server's copy finds its own deletes: each chat it holds whose file is gone from this Mac. A file that
            // is there and does not read is not a deleted chat. The main sync may have cleared its notes already.
            for key in state.uploaded.keys where key.hasPrefix("chat:") {
                guard let id = UUID(uuidString: String(key.dropFirst("chat:".count))) else { continue }
                if !FileManager.default.fileExists(atPath: paths.chats.appendingPathComponent("\(id.uuidString).json").path) { deleted.insert(id) }
            }
        }
        var plan = state.planShared(payloads, deletedChats: deleted)
        // A part of the digest that was not made again leaves the server: a month with no meeting left. A digest
        // with no month (no meeting read) deletes no month.
        if store.wantsMeetingView, let digest {
            let now = Set(digest.map(\.key))
            let months = now.contains { $0.hasPrefix("digest:meetings-") }
            plan.delete += state.uploaded.keys.filter { $0.hasPrefix("digest:") && !now.contains($0) && (months || !$0.hasPrefix("digest:meetings-")) }.sorted()
        }
        guard !plan.upload.isEmpty || !plan.delete.isEmpty else { return 0 }
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        var changed = 0
        // The digest's parts go one by one after the rest: a call that starts stops the copy before the next part.
        let rest = plan.upload.filter { $0.kind != .digest }
        let chunks = stride(from: 0, to: rest.count, by: Self.batch).map { Array(rest[$0..<min($0 + Self.batch, rest.count)]) }
            + plan.upload.filter { $0.kind == .digest }.map { [$0] }
        for chunk in chunks {
            if stop() { return changed }
            let records = try chunk.map { p -> StoredRecord in
                let type = switch p.kind {
                case .chat: Self.chatType
                case .notes: Self.notesType
                case .profile: Self.profileType
                case .commitments: Self.commitmentsType
                case .people: Self.peopleType
                case .personas: Self.personasType
                case .nextTime: Self.nextTimeType
                case .digest: Self.digestType
                }
                let name = Self.recordName(p.key)
                return StoredRecord(name: name, type: type, files: ["data": try file(p.data, "\(name).json", in: dir)])
            }
            let saved = try await store.save(records)
            let done = chunk.filter { saved.contains(Self.recordName($0.key)) }
            try update { state in
                for p in done { state.uploaded[p.key] = p.hash }
            }
            changed += done.count
        }
        if !plan.delete.isEmpty {
            let gone = try await store.delete(plan.delete.map(Self.recordName))
            let done = plan.delete.filter { gone.contains(Self.recordName($0)) }
            try update { state in
                for key in done { state.uploaded[key] = nil }
            }
            // The store has the delete now; the note of it can go. Not for the server's mirror: the main sync has
            // still to send the delete.
            if !mirror {
                let ids = Set(done.compactMap { UUID(uuidString: String($0.dropFirst("chat:".count))) })
                chats.setDeleted(chats.deleted().subtracting(ids))
            }
            changed += done.count
        }
        return changed
    }

    /// Whether the store has each of these payloads as they are now: every part of a digest arrived.
    public func holds(_ payloads: [SharedPayload]) throws -> Bool {
        let state = try loadState()
        return payloads.allSatisfy { state.uploaded[$0.key] == $0.hash }
    }

    /// "chat:<uuid>" becomes "chat-<uuid>"; the profile keeps its own name.
    static func recordName(_ key: String) -> String {
        key == "profile" ? profileName : key.replacingOccurrences(of: ":", with: "-")
    }

    // MARK: Phone

    /// Sends a phone recording to the Mac. Returns once the store has it, so the phone can keep its copy until then.
    /// A store that does not know a phone call's fields yet gets the recording without them; any other failure
    /// throws, so the next try still has them.
    public func upload(_ p: PhoneRecording, audio: URL) async throws {
        try await prepare()
        let name = PhoneRecording.recordName(p.id)
        let fields = p.fields
        func record(_ fields: [String: StoredValue]) -> StoredRecord {
            StoredRecord(name: name, type: Self.recordingType, fields: fields, files: ["audio": audio])
        }
        do {
            try await store.saveOne(record(fields))
        } catch StoreRefusal.unknownField where PhoneRecording.newFields.contains(where: { fields[$0] != nil }) {
            Log.info("The store does not know the phone call fields yet; the recording goes without them")
            try await store.saveOne(record(fields.filter { !PhoneRecording.newFields.contains($0.key) }))
        }
    }

    /// Fetches what changed since the last pull into the local folders, and returns how many records changed.
    /// The Mac leaves out meetings: it wrote them, and the copies in the store are trimmed.
    ///
    /// The change token moves only past a page whose records all arrived. A record that could not be read stops the
    /// token, so the next pull gets the page again; what did arrive is applied a second time without harm. The pull
    /// then throws, so the failure shows. A phone recording that fails does not stop the token: it goes on a list
    /// and is tried again by name (see `PendingRecording`), so one bad recording cannot hold back every other change.
    @discardableResult
    public func pull(includeMeetings: Bool = true) async throws -> Int {
        var token = try loadState().changeToken
        // A profile or a commitment book that was set aside starts empty here. Read the whole store once, so the
        // other device's copy is merged in before this device sends anything of its own.
        let recovering = Self.syncedFiles(paths).filter(StoredFile.awaitsMerge)
        if !recovering.isEmpty { token = nil }
        var changed = 0
        var imported: [String] = []
        defer {
            // An imported recording lives on the Mac now; remove the copy in the store.
            if !imported.isEmpty {
                let names = imported, store = store
                Task { await store.discard(names) }
            }
        }
        if !includeMeetings { changed += try await retryRecordings(&imported) }
        while true {
            let changes = try await store.changes(since: token)
            let before = try loadState().failures ?? [:]
            var failures = before
            var blocked: Error?
            func failed(_ name: String, _ error: Error) {
                switch Self.kind(of: error) {
                case .passes, .local:
                    Log.error("Sync could not get \(name); it is tried again on the next sync: \(error)")
                    blocked = blocked ?? error
                case .content where (failures[name] ?? 0) + 1 < Self.maxRecordFailures:
                    failures[name, default: 0] += 1
                    Log.error("Sync could not take \(name) (try \(failures[name] ?? 1) of \(Self.maxRecordFailures)): \(error)")
                    blocked = blocked ?? error
                case .content:
                    failures[name] = nil
                    Log.error("Sync gave up on \(name) after \(Self.maxRecordFailures) tries; it stays in the store: \(error)")
                }
            }
            for record in changes.modified {
                guard Self.isSafeName(record.name) else {
                    Log.error("Sync left out a record with a name that cannot be a file name")
                    continue
                }
                if record.type == Self.recordingType {
                    // Only the Mac processes recordings.
                    guard !includeMeetings else { continue }
                    // Sent again by the phone: a recording Mossad stopped trying starts fresh.
                    try update { $0.recordings?.removeAll { $0.name == record.name && $0.gaveUp == true } }
                    do {
                        try await importRecording(record)
                        imported.append(record.name)
                        changed += 1
                        try update { $0.recordings?.removeAll { $0.name == record.name } }
                    } catch {
                        try keep(record, after: error)
                    }
                    continue
                }
                do {
                    if try await store(record, includeMeetings: includeMeetings) { changed += 1 }
                    failures[record.name] = nil
                } catch {
                    failed(record.name, error)
                }
            }
            for f in changes.failed where Self.isSafeName(f.name) { failed(f.name, f.error) }
            var chatsGone: [String] = []
            var recordingsGone: [String] = []
            for deletion in changes.deleted where Self.isSafeName(deletion.name) {
                switch deletion.type {
                case Self.meetingType where includeMeetings:
                    try? FileManager.default.removeItem(at: paths.callDirectory(deletion.name))
                case Self.chatType:
                    if let id = UUID(uuidString: String(deletion.name.dropFirst("chat-".count))) {
                        // Deleted on the other device: not a delete made here, so nothing to send back.
                        ChatStore(directory: paths.chats).delete(id, record: false)
                        chatsGone.append("chat:\(id.uuidString)")
                    }
                case Self.recordingType:
                    // The phone took it back, or this Mac imported it: nothing left to wait for.
                    recordingsGone.append(deletion.name)
                    continue
                default: continue
                }
                changed += 1
            }
            let stop = blocked != nil
            try update { state in
                for key in chatsGone { state.uploaded[key] = nil }
                state.recordings?.removeAll { recordingsGone.contains($0.name) }
                state.failures = failures.isEmpty ? nil : failures
                if !stop { state.changeToken = changes.token }
            }
            if let blocked { throw blocked }
            token = changes.token
            if !changes.more {
                // The whole store was read: whatever copy it has of a recovered file is merged in now.
                for url in recovering { StoredFile.merged(url) }
                return changed
            }
        }
    }

    /// The files that both devices write, and that must take the other device's copy first after a recovery.
    static func syncedFiles(_ paths: Paths) -> [URL] {
        [paths.coach.appendingPathComponent(CoachProfile.fileName), paths.commitments.appendingPathComponent(CommitmentBook.fileName),
         paths.nextTime.appendingPathComponent(NextTimeBook.fileName)]
    }

    /// No store is connected, so there is no other copy to wait for: a recovered file is what there is.
    public static func nothingToMerge(paths: Paths) {
        for url in syncedFiles(paths) { StoredFile.merged(url) }
    }

    // MARK: Phone recordings that did not import

    /// Puts a recording that failed on the list, or updates it. The list is tried again with a growing pause.
    /// The 7 days count only from a failure that is about the recording; a full disk or no network never ends it.
    private func keep(_ record: ChangedRecord, after error: Error) throws {
        let time = now(), kind = Self.kind(of: error)
        try update { state in
            var list = state.recordings ?? []
            var p = list.first { $0.name == record.name }
                ?? PendingRecording(name: record.name, start: record.fields["start"]?.date, end: record.fields["end"]?.date,
                                    title: record.fields["title"]?.string, firstFailure: time, attempts: 0, next: time, reason: "",
                                    kind: record.fields["kind"]?.string, person: record.fields["person"]?.string,
                                    personID: record.fields["personID"]?.string)
            p.attempts += 1
            p.reason = String(String(describing: error).prefix(300))
            p.next = time.addingTimeInterval(Self.recordingBackoff[min(p.attempts, Self.recordingBackoff.count) - 1])
            if kind == .content {
                p.countedSince = p.countedSince ?? time
                if time.timeIntervalSince(p.countedSince ?? time) >= Self.recordingGiveUp { p.gaveUp = true }
            }
            list.removeAll { $0.name == record.name }
            list.append(p)
            state.recordings = list
            if p.gaveUp == true {
                Log.error("The iPhone recording \(record.name) could not be imported for 7 days; Mossad stops trying. It stays in the store and on the iPhone: \(error)")
            } else {
                Log.error("Importing the iPhone recording \(record.name) failed (try \(p.attempts)); the next try is at \(p.next.formatted(date: .omitted, time: .shortened)): \(error)")
            }
        }
    }

    /// Tries the recordings on the list whose pause is over. Returns how many were imported.
    private func retryRecordings(_ imported: inout [String]) async throws -> Int {
        let due = (try loadState().recordings ?? []).filter { $0.gaveUp != true && $0.next <= now() }
        var done = 0
        for p in due {
            let known = ChangedRecord(name: p.name, type: Self.recordingType, fields: p.fields, assetKeys: ["audio"])
            do {
                guard let record = try await store.refetch(known) else {
                    try update { $0.recordings?.removeAll { $0.name == p.name } }
                    continue
                }
                try await importRecording(record)
                imported.append(p.name)
                done += 1
                try update { $0.recordings?.removeAll { $0.name == p.name } }
            } catch {
                try keep(known, after: error)
            }
        }
        return done
    }

    /// The recordings the owner must hear about now, each one time: one that has not arrived for a day, and one
    /// that Mossad stopped trying.
    public func recordingNotices() throws -> [PendingRecording] {
        let time = now()
        var out: [PendingRecording] = []
        try update { state in
            for i in (state.recordings ?? []).indices {
                let p = state.recordings![i]
                if p.gaveUp == true, p.toldGaveUp != true {
                    state.recordings![i].toldGaveUp = true
                    state.recordings![i].told = true
                    out.append(p)
                } else if p.gaveUp != true, p.told != true, time.timeIntervalSince(p.firstFailure) >= Self.recordingTellAfter {
                    state.recordings![i].told = true
                    out.append(p)
                }
            }
        }
        return out
    }

    /// Turns a phone recording into a call. Returns once the call exists here, including from an earlier pull;
    /// throws when it could not be made, so the store keeps its copy and a later pull tries again.
    private func importRecording(_ record: ChangedRecord) async throws {
        var id = String(record.name.dropFirst("rec-".count))
        guard !id.isEmpty, !id.hasPrefix("."), var recording = PhoneRecording(id: id, fields: record.fields) else {
            throw MissingAsset(name: record.name)
        }
        func exists(_ id: String) -> Bool {
            FileManager.default.fileExists(atPath: paths.callDirectory(id).appendingPathComponent(CallRecord.fileName).path)
        }
        if exists(id) {
            // Call IDs are start times on both devices. A Mac call that began in the same second is another
            // meeting; the recording then gets its own ID instead of being taken as imported.
            guard let mine = try? CallRecord.load(from: paths.callDirectory(id)), mine.bundleID != PhoneRecording.bundleID else { return }
            id += "-iphone"
            if exists(id) { return }
        }
        guard let data = try await store.data(record, "audio") else { throw MissingAsset(name: record.name) }
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let audio = try file(data, "\(id).m4a", in: dir)
        recording.id = id
        try PhoneRecording.importAudio(audio, recording: recording, into: paths)
        Log.info("Imported the iPhone recording \(id)")
    }

    /// Returns whether the record changed something here. Throws when its data could not be fetched or read.
    private func store(_ record: ChangedRecord, includeMeetings: Bool) async throws -> Bool {
        func data(_ key: String) async throws -> Data? { try await store.data(record, key) }
        func decoded<T: Decodable>(_ type: T.Type) async throws -> T {
            guard let raw = try await data("data") else { throw MissingAsset(name: record.name) }
            return try JSONDecoder.callRecord.decode(T.self, from: raw)
        }
        switch record.type {
        case Self.meetingType where includeMeetings:
            let dir = paths.callDirectory(record.name)
            let call = try await data("record"), coach = try await data("coach")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let call { try call.write(to: dir.appendingPathComponent("call.json"), options: .atomic) }
            if let coach {
                var remote = try JSONDecoder.callRecord.decode(CoachReview.self, from: coach)
                // Ratings or replies made here and not yet merged by the Mac stay.
                if let local = CoachReview.load(in: dir) { remote = remote.mergingNotes(from: local) }
                try remote.save(in: dir)
            }
        case Self.profileType:
            let remote = try await decoded(CoachProfile.self)
            // Throws when the file here cannot be read: it is moved aside first, never merged over as if empty.
            let local = try CoachProfile.load(from: paths.coach)
            // The Mac's coach writes the coaching fields; the phone takes them, the Mac keeps its own.
            // After a recovery the profile here is empty, so the Mac takes its own coaching fields back too.
            let merged = local.merged(with: remote, takeCoaching: includeMeetings || StoredFile.awaitsMerge(Self.syncedFiles(paths)[0]))
            // A copy that still holds a moved call or person (a device of an older release): send the clean one again.
            if merged.pushesAgain(after: remote) { try update { $0.uploaded["profile"] = nil } }
            guard merged != local else { return false }
            try merged.save(to: paths.coach)
            // The answers to the cards that came from the other device are kept with their calls too.
            // Only the calls whose answers changed: their folders, and no other.
            let before = Set(local.answers)
            for callID in Set(merged.answers.filter { !before.contains($0) }.map(\.callID)) {
                FindingStore.mirror(merged.answers, callID: callID, paths: paths)
            }
        case Self.chatType:
            // The phone pulls the meetings; only the Mac moves a meeting and counts what it did not keep.
            guard try Self.takeChat(try await decoded(Chat.self), paths: paths, mac: !includeMeetings) else { return false }
        case Self.commitmentsType:
            let remote = try await decoded(CommitmentBook.self)
            let local = try CommitmentBook.load(from: paths.commitments)
            let merged = local.merged(with: remote)
            if merged.pushesAgain(after: remote) { try update { $0.uploaded["commitments"] = nil } }
            guard merged != local else { return false }
            try merged.save(to: paths.commitments)
        case Self.nextTimeType:
            let remote = try await decoded(NextTimeBook.self)
            let local = try NextTimeBook.load(from: paths.nextTime)
            let merged = local.merged(with: remote)
            if merged.pushesAgain(after: remote) { try update { $0.uploaded["next-time"] = nil } }
            guard merged != local else { return false }
            try merged.save(to: paths.nextTime)
        case Self.peopleType where includeMeetings:
            // The phone keeps the Mac's people as its people file. The Mac is the one writer; it leaves its own copy.
            guard let raw = try await data("data") else { throw MissingAsset(name: record.name) }
            _ = try JSONDecoder.callRecord.decode(SyncedPeople.self, from: raw)
            let file = paths.people.appendingPathComponent(PeopleStore.fileName)
            guard (try? Data(contentsOf: file)) != raw else { return false }
            try FileManager.default.createDirectory(at: paths.people, withIntermediateDirectories: true)
            try raw.write(to: file, options: .atomic)
        case Self.personasType where includeMeetings:
            // The phone keeps the Mac's shown traits as they are. The Mac is the one writer.
            guard let raw = try await data("data") else { throw MissingAsset(name: record.name) }
            _ = try JSONDecoder.callRecord.decode(SyncedPersonas.self, from: raw)
            let file = paths.coach.appendingPathComponent(SyncedPersonas.fileName)
            guard (try? Data(contentsOf: file)) != raw else { return false }
            try FileManager.default.createDirectory(at: paths.coach, withIntermediateDirectories: true)
            try raw.write(to: file, options: .atomic)
        case Self.notesType:
            let notes = try await decoded(ReviewNotes.self)
            let dir = paths.callDirectory(String(record.name.dropFirst("notes-".count)))
            guard let review = CoachReview.load(in: dir) else { return false }
            var incoming = review
            incoming.feedback = notes.feedback
            incoming.thread = notes.thread
            let merged = review.mergingNotes(from: incoming)
            guard merged != review else { return false }
            try merged.save(in: dir)
        default:
            return false
        }
        return true
    }
}

extension CloudSync {
    /// A chat from the other device, merged with the one here. A chat about a meeting whose move waits is not kept
    /// (`ChatStore.MovingCall`): it is counted for the owner's sentence (`MovingChats`), and one that is new here is
    /// deleted as a chat deleted here, so the next push takes it out of the store and it never comes back to this
    /// profile after the meeting left. A chat that is here already stays as it is: a cancelled move keeps it.
    static func takeChat(_ remote: Chat, paths: Paths, mac: Bool = true) throws -> Bool {
        let chats = ChatStore(directory: paths.chats)
        // A chat deleted here stays deleted; the next push deletes it in the store.
        guard !chats.deleted().contains(remote.id) else { return false }
        let local = try chats.load(remote.id)
        let kept = local.map { Chat.merged($0, remote) } ?? remote
        guard kept != local else { return false }
        do {
            try chats.save(kept)
        } catch is ChatStore.MovingCall {
            guard mac else { return false }
            if let callID = remote.callID { MovingChats.refused(callID, paths: paths) }
            if local == nil { chats.delete(remote.id) }
            return false
        }
        return true
    }
}
