import Foundation
import MossadCore

/// What a person's page reads of the people store and the voice samples. A preview has no running store: it reads
/// the files and writes nothing.
extension AppController {
    /// Changes when a saved person's name or any address changes, or the company domains do: the pages' caches key on it.
    var peopleStamp: Int {
        var h = Hasher()
        for p in library.profiles { h.combine(p.name); h.combine(p.emails) }
        h.combine(CompanyDomains.current)
        h.combine(library.identity?.people.people.map(\.updated))
        return h.finalize()
    }

    /// The saved person of a name on the People page.
    func savedPerson(of profile: VoiceProfile) -> Person? {
        if let store = library.identity?.people {
            return store.id(forVoiceName: profile.name, isOwner: profile.isOwner).flatMap { store.person($0) }
        }
        guard isInert else { return nil }
        let people = PeopleStore.peek(in: paths.people) ?? []
        return PeopleStore.id(forVoiceName: profile.name, isOwner: profile.isOwner, in: people).flatMap { id in people.first { $0.id == id } }
    }

    /// The person's voice samples with where each came from; nil when the samples' file is not there.
    func voiceSamples(of profile: VoiceProfile) -> [VoiceSample]? {
        guard let person = savedPerson(of: profile) else { return nil }
        let store = library.identity?.samples ?? (isInert ? VoiceSampleStore(directory: paths.voices) : nil)
        return store?.samples(of: person.id)
    }

    /// The names whose person shows "From your directory" (`DirectoryMark`). It reads files: call it off the main thread.
    nonisolated static func directoryMarks(_ profiles: [VoiceProfile], library: VoiceLibrary, paths: Paths, inert: Bool) -> Set<String> {
        let people = library.identity?.people.people ?? (inert ? PeopleStore.peek(in: paths.people) ?? [] : [])
        let samples = library.identity?.samples.samples ?? (inert ? VoiceSampleStore.peek(in: paths.voices) ?? [] : [])
        return DirectoryMark.names(profiles: profiles, people: people, samples: samples, given: GeminiPeopleBook.knownGiven(paths))
    }
}

// MARK: The owner's clicks on the Overview

extension AppController {
    /// Saves a click on a person's page off the main thread, then the page is made again from the files. The page
    /// itself shows the click at once (`PersonPageData.applying`). A preview writes nothing.
    func applyPersonPage(_ edit: PersonPageEdit, person id: String, name: String) {
        guard !isInert, !isSecondCopy else { return }
        let paths = paths, saved = personaPeople, now = Date()
        // A page that closed for a rename still holds the name of before: the person is found by the id.
        let name = saved.name(of: saved.canonical(id)) ?? name
        if case .notRight(let point) = edit {
            // The coach's memory has one writer; the next read is told never to write these words again.
            Self.answerWriter.async {
                let changed: Bool
                do {
                    var profile = try CoachProfile.load(from: paths.coach)
                    let before = profile
                    profile.notRight(point: point, of: name, people: saved, now: now)
                    changed = profile != before
                    if changed { try profile.save(to: paths.coach) }
                } catch {
                    Log.error("Person page: \"Not right\" on a point of a read was not saved: \(error)")
                    Task { @MainActor in PersonPageModel.shared.edited() }
                    return
                }
                Task { @MainActor in
                    if changed {
                        Log.info("Person page: the owner called a point of a read not right")
                        self.coachVersion += 1
                        self.syncNow()
                    }
                    PersonPageModel.shared.edited()
                }
            }
            return
        }
        Task {
            let changed = await Task.detached(priority: .userInitiated) { () -> Bool in
                do {
                    switch edit {
                    case .archetypeRefused: return try PersonaStore(paths: paths).refuseArchetype(of: id, saved: saved, now: now)
                    case .archetypeRenamed(let typed): return try PersonaStore(paths: paths).renameArchetype(of: id, to: typed, saved: saved, now: now)
                    case .askedAbout(let fact): return try SmallTalkStore(paths: paths).markAsked(factID: fact, at: now)
                    case .deletedFact(let fact): return try SmallTalkStore(paths: paths).delete(factID: fact)
                    case .notRight: return false
                    }
                } catch {
                    Log.error("Person page: a change was not saved: \(error)")
                    return false
                }
            }.value
            if changed {
                switch edit {
                case .archetypeRefused, .archetypeRenamed:
                    Log.info("Person page: the owner changed an archetype")
                    // The reads that the other pages and the phone's copy hold follow.
                    coachVersion += 1
                case .deletedFact: Log.info("Person page: the owner deleted a line of small talk")
                case .askedAbout, .notRight: break
                }
            }
            PersonPageModel.shared.edited()
        }
    }

    /// "Ask about the trip to Italy" becomes a point for the next time with the person.
    func addAskAbout(_ fact: SmallTalkFact, person id: String, name: String) {
        guard let words = SmallTalkRules.askWords(fact) else { return }
        changeNextTime { $0.add(words, personID: id, personName: name) }
    }

    /// Settings > Coach, where the owner says yes to the first reads.
    func openCoachSettings() {
        UserDefaults.standard.set(SettingsPage.coach.rawValue, forKey: "settingsPage")
        open(.settings)
    }

    /// The Meetings list with the search for a phrase that the person says often.
    func showPhrase(_ phrase: String, of name: String) {
        meetingQuery = PersonPageWords.phraseQuery(name: name, phrase: phrase)
        open(.meetings)
    }
}
