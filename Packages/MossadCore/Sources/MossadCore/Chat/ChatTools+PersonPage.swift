import Foundation

/// The one maker of what the person page shows about a person. The Mac's page, the profile PDF, and `read_person`
/// all take it from here, so none of them has a rule of its own. Everything is only read.
extension ChatTools {
    /// Nil for an id that is no live person; a merged record is read as the person who took it in. The place is
    /// this value of the tools: `personaTraits` says whether the coach's read shows here. `phrases`: the person's
    /// phrases when the caller keeps them; nil counts them now, over every meeting. `smallTalk` false reads no
    /// small talk at all, and small talk is the coach's memory of a person, so it shows only where the read does.
    /// A meeting that `records` does not hold gives nothing.
    public func personPage(_ id: String, phrases: [SignaturePhrase]? = nil, smallTalk: Bool = true, now: Date? = nil,
                           calendar: Calendar = .current) -> PersonPageData? {
        guard let p = saved.person(id) else { return nil }
        let now = now ?? self.now
        let pid = p.id.rawValue, name = p.displayName, first = PersonNames.first(name)
        let people = coachPeople
        // Two saved people with this name: what is kept or counted by the name can be the other one's.
        let shared = Self.sharedName(name, in: savedPeople)
        var page = PersonPageData(person: pid, name: name, first: first, isOwner: p.isOwner, sharedName: shared,
                                  showsRead: !shared && people.showsRead(of: pid, shows: personaTraits))
        let memory = shownProfile
        if p.isOwner {
            // The owner's own read keeps its older form; nothing else of the page is about the owner.
            if page.showsRead { page.read = memory.note(on: name, people: people)?.value.brief.flatMap { $0.shows(ofOwner: true) ? $0 : nil } }
            return page
        }
        let meetings = PersonMeetings(records: records, name: name, people: filterPeople, now: now)
        if PersonPulse.starts(meetings).contains(where: { $0 <= now }) { page.pulse = PersonPulse.make(meetings, now: now, calendar: calendar) }
        // For a person who keeps no read, and where the name is two people, the Pulse alone: it is a count of meetings.
        guard !shared, !people.notProfiled.contains(pid) else { return page }

        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        page.oneOnOne = Self.mostlyAlone(meetings, records: byID, owner: owner)
        page.talk = Self.talk(PersonRelation(name: name, personID: pid, owner: owner, records: records, nameIsUnique: true, now: now, calendar: calendar))
        page.phrases = phrases ?? SignaturePhrases.compute(records: records, saved: people, owner: owner, names: phraseNames, now: now)[pid] ?? []
        guard let paths else { return page }
        if smallTalk, settings.smallTalk, page.showsRead {
            let standing = SmallTalkRules.standing(SmallTalkStore(paths: paths).facts(of: pid, saved: people, readOnly: true), records: byID, saved: people)
            page.smallTalk = SmallTalkRules.shown(standing)
            page.askAbout = SmallTalkRules.askAbout(standing, now: now, calendar: calendar)
        }
        guard page.showsRead else { return page }

        let answers = profile.answers
        let bar = PersonReadBar.all(records: records, ledger: PersonaLedger.load(from: PersonaStore(paths: paths).directory), saved: people, owner: owner)[pid]
        let reads = PersonReadLedger.load(from: paths.coach)
        let status = PersonReadStatus.of(first: first, bar: bar, brief: memory.note(on: name, people: people)?.value.brief,
                                         round: reads.round(model: peopleModel, now: now), triesAgain: reads.triesAgain(person: pid, now: now))
        switch status {
        case .read(let brief):
            page.read = brief
            page.readPoints = Self.readPoints(brief, person: pid, records: byID, saved: people)
        // A request that failed has no button in Settings: its line is plain, as the line of the bar is.
        case .needsMore(let line), .triesAgain(let line): page.readNeeds = line
        case .reading(let line): page.readComing = line
        case .waitsForYes(let line): page.readNeedsYes = line
        }

        let store = PersonaStore(directory: PersonaStore(paths: paths).directory, readOnly: true)
        // What the People model made of the read shows only with the read itself. The owner's own places are no
        // part of a person's read: they show beside any dials.
        // A dial, a chip, or a tile that stands on a point the owner called not right goes with the point, at once.
        let points = page.read?.pointIDs
        let whole = points == nil ? nil : store.persona(of: pid, saved: people)?.portrait
        let portrait = points.flatMap { whole?.standing(on: $0) }
        let me = people.owner.map(people.canonical)
        let ownerPortrait = me.flatMap { people.notProfiled.contains($0) ? nil : store.persona(of: $0, saved: people)?.portrait }
        // A moment whose line is no longer the person's, or whose meeting is not here, is no proof.
        func link(_ moments: [PersonaPointer]) -> URL? {
            for m in moments {
                guard let r = byID[m.callID], let line = m.utterance(in: r, person: pid, saved: people) else { continue }
                return PersonaPointer(callID: r.id, at: line.start, line: m.line).link
            }
            return nil
        }
        let traits = PersonaReads.traits(of: pid, paths: paths, saved: people, answers: answers, readOnly: true)
        let mine = PersonaReads.ownerTraits(paths: paths, saved: people, answers: answers, readOnly: true)
        let dials = PersonaDials.make(person: traits, owner: mine, oneOnOne: page.oneOnOne, portrait: portrait, ownerPortrait: ownerPortrait, link: { link($0.moments) })
        // Six tracks with no dot say nothing.
        page.dials = dials.contains { $0.person != nil } ? dials : []
        // Each sentence from the same source as its dial.
        page.pairs = PersonaPairs.rows(person: traits, owner: mine, first: first, oneOnOne: page.oneOnOne,
                                       sides: PersonaDials.sides(person: traits, owner: mine, oneOnOne: page.oneOnOne, portrait: portrait, ownerPortrait: ownerPortrait))
        if let archetype = PersonaReads.archetype(of: pid, paths: paths, saved: people, answers: answers, readOnly: true) {
            if archetype.fromRead {
                // Written from the read: it shows where the read shows.
                if let read = page.read {
                    page.archetype = archetype
                    if let whole, let points {
                        if whole.superpowerGone(read: points) { page.archetype?.superpower = "" }
                        if whole.kryptoniteGone(read: points) { page.archetype?.kryptonite = "" }
                    }
                    page.archetypeChips = (portrait?.chips ?? []).enumerated().map {
                        PersonPageData.Chip(id: "portrait|\($0.offset)", words: $0.element.words, link: link($0.element.moments))
                    }
                    page.archetypeCalls = portrait?.calls ?? read.calls
                }
            } else {
                page.archetype = archetype
                page.archetypeChips = archetype.traits.prefix(3).compactMap { id in traits.first { $0.id == id && $0.isShown } }.map {
                    PersonPageData.Chip(id: $0.id, words: PersonaChipWords.words(dimension: $0.dimension, value: $0.value), calls: $0.supportCalls)
                }
                page.archetypeCalls = Set(traits.filter(\.isShown).flatMap { $0.support.map(\.callID) }).count
            }
        }
        return page
    }

    /// The People model of now by the settings, which the owner's yes to the first reads is for. Nil while the
    /// provider has no model chosen.
    var peopleModel: String? { ModelJob.people.resolved(provider: settings.aiProvider, choices: settings.models).nonBlank }

    /// The words that are no phrase of a person: the names of people and companies.
    var phraseNames: Set<String> {
        var names = Set(savedPeople.flatMap { [$0.displayName] + $0.forms.map(\.text) + [$0.company].compactMap { $0 } })
        for r in records { names.formUnion(r.speakerNames.values); names.formUnion(r.attendees) }
        names.insert(owner)
        return names.filter { !$0.isEmpty }
    }

    /// Whether at least half of the meetings the person spoke in were the owner and that person alone, by the
    /// persona step's own rule of a 1:1 (`PersonaExtractor.setting`), which is the setting a habit carries.
    static func mostlyAlone(_ meetings: PersonMeetings, records: [String: CallRecord], owner: String) -> Bool {
        let spoke = meetings.rows.filter { $0.part == .spoke }.compactMap { records[$0.id] }
        guard !spoke.isEmpty else { return false }
        return spoke.filter { PersonaExtractor.setting($0, owner: owner) == .oneOnOne }.count * 2 >= spoke.count
    }

    /// The talk split needs two meetings: one meeting is an anecdote.
    static let talkMeetings = 2

    /// The numbers of "You and <first>", each from `PersonRelation`, the rule of the page's "Together" numbers.
    static func talk(_ r: PersonRelation) -> PersonPageData.Talk? {
        guard r.calls > 0 else { return nil }
        var talk = PersonPageData.Talk()
        func two(_ mine: TimeInterval, _ theirs: TimeInterval) -> PersonPageData.Two? {
            mine + theirs > 0 ? PersonPageData.Two(you: mine / (mine + theirs), them: theirs / (mine + theirs)) : nil
        }
        if r.oneOnOneCalls >= talkMeetings, let share = r.oneOnOne.flatMap({ two($0.mine, $0.theirs) }) {
            talk.share = share
            talk.caption = PersonPageData.Talk.oneOnOnesCaption
        } else if r.calls >= talkMeetings, let share = two((r.oneOnOne?.mine ?? 0) + (r.group?.mine ?? 0), (r.oneOnOne?.theirs ?? 0) + (r.group?.theirs ?? 0)) {
            talk.share = share
            talk.shareOfOneOnOnes = false
            talk.caption = PersonPageData.Talk.togetherCaption
        }
        if let you = r.iInterruptPerHour, let them = r.theyInterruptPerHour { talk.cutIns = PersonPageData.Two(you: you, them: them) }
        if let you = r.myQuestionsPerCall, let them = r.theirQuestionsPerCall { talk.questions = PersonPageData.Two(you: you, them: them) }
        return talk.isEmpty ? nil : talk
    }

    /// For the headline and each point: its id, "in 6 of 30 calls", and the moments whose line is still that
    /// person's in a meeting the tools hold.
    static func readPoints(_ brief: PersonBrief, person: String, records: [String: CallRecord], saved: CoachPeople) -> [String: PersonPageData.PointDetail] {
        func detail(id: String, moments: [PersonaPointer]?, calls: Int?) -> PersonPageData.PointDetail {
            let proofs = (moments ?? []).compactMap { m -> PersonPageData.Proof? in
                guard let r = records[m.callID], let line = m.utterance(in: r, person: person, saved: saved) else { return nil }
                return PersonPageData.Proof(callID: r.id, at: line.start, day: r.start, words: line.text,
                                            link: PersonaPointer(callID: r.id, at: line.start, line: m.line).link)
            }
            let count = calls.flatMap { n -> String? in
                guard n > 0 else { return nil }
                let total = max(brief.calls, n)
                return "in \(n) of \(total) \(total == 1 ? "call" : "calls")"
            }
            return PersonPageData.PointDetail(id: id, count: count, proofs: proofs, moments: moments?.count ?? 0)
        }
        var out: [String: PersonPageData.PointDetail] = [:]
        if brief.headline.nonBlank != nil {
            let id = PersonBrief.Point.id(of: brief.headline)
            out[id] = detail(id: id, moments: brief.headlineMoments, calls: nil)
        }
        for point in brief.sections.flatMap(\.points) {
            let id = PersonPageData.id(of: point)
            out[id] = detail(id: id, moments: point.moments, calls: point.calls)
        }
        return out
    }
}
