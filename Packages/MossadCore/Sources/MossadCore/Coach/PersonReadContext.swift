import Foundation

extension PersonReadEvidence {
    /// What every person's pack reads of the whole profile, made once for a run: who has which read calls, how
    /// often each person shows each counted habit, and each person's talk numbers. Pure.
    public struct Context: Sendable {
        struct TalkKey: Hashable, Sendable {
            var metric: PersonMetric
            var oneOnOne: Bool?
        }

        /// The talk numbers the writer gets, in this order.
        static let talkKeys: [TalkKey] = [
            TalkKey(metric: .talkShare, oneOnOne: true), TalkKey(metric: .talkShare, oneOnOne: false), TalkKey(metric: .questionsPerHour, oneOnOne: nil),
            TalkKey(metric: .cutInsPerHour, oneOnOne: nil), TalkKey(metric: .longestTurn, oneOnOne: nil),
        ]
        /// A median of fewer meetings, or of fewer people, is noise: it is left out.
        static let talkMeetings = 3
        static let talkPeople = 3
        /// A person shows a habit with this many calls: one call is an anecdote.
        static let showCalls = 2

        public let owner: String
        public let saved: CoachPeople
        let records: [String: CallRecord]
        let personas: [String: Persona]
        let answers: [FindingAnswer]
        /// By person id: the read calls, each with the person's speaker keys in it.
        let read: [String: [String: Set<String>]]
        let talkSeconds: [String: TimeInterval]
        /// By person id, for the people with enough read calls: the calls that show each habit value.
        let counts: [String: [String: Int]]
        let talk: [String: [TalkKey: (value: Double, meetings: Int)]]
        let tags: Set<String>
        let titleWords: Set<String>
        let names: Set<String>

        /// `personas`: each person's file as `PersonaStore.persona(of:saved:)` gives it, under the id of now.
        /// `facts`: the meetings as rows of history (`MeetingFactsCache`), for the talk numbers.
        public init(records all: [CallRecord], personas files: [Persona], ledger: PersonaLedger, saved: CoachPeople, owner: String, facts: [MeetingFacts],
                    answers: [FindingAnswer] = []) {
            self.owner = owner
            self.saved = saved
            self.answers = answers
            let off = saved.notProfiled
            let written = all.filter { $0.status == .written && $0.moveTo == nil }
            records = Dictionary(written.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            personas = Dictionary(files.map { (saved.isEmpty ? $0.person : saved.canonical($0.person), $0) }, uniquingKeysWith: { a, _ in a })

            var read: [String: [String: Set<String>]] = [:], seconds: [String: TimeInterval] = [:]
            for r in written where !r.isNotesOnly && !r.utterances.isEmpty && ledger.wasRead(r.id) {
                // The persona step's own rule of who is a subject of a call. The owner is never a subject of a read.
                for s in PersonaExtractor.speakers(in: r, saved: saved, owner: owner, excluded: off) where s.name != owner && !saved.isOwner(name: s.name) {
                    let id = saved.canonical(s.person)
                    read[id, default: [:]][r.id] = s.keys
                    seconds[id, default: 0] += r.utterances.filter { s.keys.contains($0.speakerKey) }.reduce(0) { $0 + max(0, $1.end - $1.start) }
                }
            }
            self.read = read
            talkSeconds = seconds

            var counts: [String: [String: Int]] = [:]
            for (person, calls) in read where calls.count >= PersonReadBar.calls {
                guard let persona = personas[person] else { counts[person] = [:]; continue }
                var own: [String: Int] = [:]
                for t in PersonaTraits.build(persona, answers: answers) where t.state != .rejected {
                    let n = Set(t.support.map(\.callID)).intersection(calls.keys).count
                    if n > 0 { own["\(t.dimension)|\(t.value)"] = n }
                }
                counts[person] = own
            }
            self.counts = counts

            var values: [String: [TalkKey: [Double]]] = [:]
            for f in facts {
                for p in f.people where !p.isOwner && p.isMain {
                    let known = p.personID.flatMap { saved.knows($0) ? saved.canonical($0) : nil }
                    guard let id = known ?? saved.id(of: p.name).map(saved.canonical), !off.contains(id) else { continue }
                    for key in Self.talkKeys {
                        if let one = key.oneOnOne, one != (f.size == .oneOnOne) { continue }
                        if let v = p.values[key.metric] { values[id, default: [:]][key, default: []].append(v) }
                    }
                }
            }
            talk = values.mapValues { byKey in
                byKey.compactMapValues { v in v.count >= Self.talkMeetings ? median(of: v).map { ($0, v.count) } : nil }
            }

            tags = Set(written.flatMap(\.tags).map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            titleWords = Set(written.flatMap { $0.title.lowercased().split { !$0.isLetter }.map(String.init) }.filter { $0.count >= 2 })
            var names = Set(saved.others.map(\.name))
            for r in written { for name in r.speakerNames.values where !name.hasPrefix("Speaker ") && name != owner { names.insert(name) } }
            self.names = names
        }

        /// The people with a read call, by id.
        public var people: [String] { read.keys.sorted() }

        /// How far a person is from a read.
        public func bar(of person: String) -> PersonReadBar {
            let calls = read[person] ?? [:]
            let days = Set(calls.keys.compactMap { records[$0] }.map { Self.day($0.start) })
            return PersonReadBar(calls: calls.count, days: days.count, talkSeconds: talkSeconds[person] ?? 0)
        }

        static func day(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 86_400).rounded(.down)) }

        /// The other people a habit is compared with: not the person, with enough read calls.
        func pool(without person: String) -> [String] { counts.keys.filter { $0 != person }.sorted() }

        func others(for key: String, without person: String) -> Others? {
            let pool = pool(without: person)
            guard !pool.isEmpty else { return nil }
            let rates = pool.compactMap { id -> Double? in
                guard let n = counts[id]?[key], n >= Self.showCalls, let m = read[id]?.count, m > 0 else { return nil }
                return Double(n) / Double(m)
            }
            return Others(people: pool.count, show: rates.count, medianRate: median(of: rates))
        }

        func talkNumbers(of person: String) -> [Talk] {
            let pool = pool(without: person)
            return Self.talkKeys.compactMap { key in
                guard let own = talk[person]?[key] else { return nil }
                let theirs = pool.compactMap { talk[$0]?[key]?.value }
                let known = theirs.count >= Self.talkPeople
                return Talk(metric: key.metric, oneOnOne: key.oneOnOne, value: own.value, meetings: own.meetings, others: known ? median(of: theirs) : nil,
                            people: known ? theirs.count : 0)
            }
        }
    }
}

extension PersonReadEvidence.Context {
    /// The context from what is on disk. It only reads. `facts`: the app gives its cache's rows; nil reads every
    /// meeting once here.
    public static func load(paths: Paths, owner: String, facts: [MeetingFacts]? = nil) -> PersonReadEvidence.Context {
        let identity = OwnerIdentity.read(name: owner, paths: paths)
        let records = ProcessingQueue(paths: paths).allRecords().map(identity.withCurrentName)
        let saved = CoachPeople.read(paths: paths)
        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: true)
        let ids = Set(store.people().map { saved.isEmpty ? $0 : saved.canonical($0) })
        let personas = ids.sorted().compactMap { store.persona(of: $0, saved: saved) }
        let answers = CoachProfile.peek(in: paths.coach).answers
        return PersonReadEvidence.Context(records: records, personas: personas, ledger: PersonaLedger.load(from: store.directory), saved: saved, owner: owner,
                                          facts: facts ?? MeetingFactsCache().facts(for: records, owner: owner), answers: answers)
    }
}

extension CoachProfile {
    /// The memory as it is on disk, only read: a file that does not decode is left where it is, and reads as empty.
    public static func peek(in dir: URL) -> CoachProfile {
        (try? Data(contentsOf: dir.appendingPathComponent(fileName))).flatMap { try? JSONDecoder.coach.decode(CoachProfile.self, from: $0) } ?? CoachProfile()
    }
}

extension PersonReadBar {
    /// How far each person with a read call is from a read, by person id: for the page's "needs more" line.
    public static func all(records: [CallRecord], ledger: PersonaLedger, saved: CoachPeople, owner: String) -> [String: PersonReadBar] {
        let context = PersonReadEvidence.Context(records: records, personas: [], ledger: ledger, saved: saved, owner: owner, facts: [])
        return Dictionary(uniqueKeysWithValues: context.people.map { ($0, context.bar(of: $0)) })
    }
}
