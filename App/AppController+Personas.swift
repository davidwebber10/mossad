import AppKit
import Foundation
import MossadCore

/// The coach's reads of how each person thinks: the step after the coach's run, the reads the pages show, the
/// per-person switch, and the cover while the owner shares the screen or records a call with that person.
extension AppController {
    /// Calls the in-app step reads in one run; the first fill (`Mossad --persona-fill`) reads the older ones.
    static let personaCallsPerRun = 10

    var personasOn: Bool { coachEnabled && personaEnabled }

    /// The coach's memory as the pages show it: nothing it learned about a person who keeps no read. A view; the
    /// file keeps it all.
    var visibleCoachProfile: CoachProfile { shownCoachProfile.withoutCoachData(on: personaPeople, owner: ownerName, reads: personasOn) }

    /// The people for the reads: the store's when it runs, else a look at `people.json` that only reads (a preview,
    /// or the time before the store is ready). The reads are by id, so they need the ids either way.
    var personaPeople: CoachPeople {
        let shown = shownCoachPeople
        return shown.isEmpty ? coachPeopleCache.value(1, version: coachVersion) { CoachPeople.read(paths: paths) } : shown
    }

    /// The person id of a name, on a sure match.
    func personID(of name: String) -> String? {
        let saved = personaPeople
        return saved.id(of: name).map(saved.canonical)
    }

    /// The read of a person, when the person has one and the owner keeps reads.
    func persona(of name: String) -> PersonaSummary? {
        guard personasOn else { return nil }
        return personID(of: name).flatMap { personaReads[$0] }
    }

    /// The per-person switch. True for a name that is no saved person: there is nothing to keep.
    func keepsRead(_ name: String) -> Bool {
        guard let id = personID(of: name) else { return true }
        return !personaPeople.notProfiled.contains(id)
    }

    /// Off stops new evidence and deletes what the coach kept about the person. The meetings stay.
    func setKeepsRead(_ name: String, _ on: Bool) {
        guard let store = library.identity?.people, let id = personID(of: name) else { return }
        do {
            try store.setDoNotProfile(!on, for: PersonID(rawValue: id))
            // The coach's memory is kept as it is: the pages and the tools hide it while the switch is off, and the
            // next sync overwrites the copies that left the Mac without it.
            if !on { forgetReads(of: id) } else { rereadCalls(of: id) }
            Log.info(on ? "The coach keeps a read on a person again" : "The coach keeps no read on a person; its files are deleted")
        } catch {
            Log.error("The switch for a person's read was not saved: \(error)")
        }
        coachPeopleCache.set(0, version: coachVersion + 1, value: CoachPeople(people: store.people))
        coachVersion += 1
        syncNow()
    }

    /// A person who is gone (deleted, or made only by a meeting that moved): what the coach kept of how they think,
    /// and their line in the ledger of the reads.
    func forgetPersona(_ id: String) {
        let ids = forgetReads(of: id), dir = paths.coach
        whenNoStepRuns { ids.forEach { PersonReadLedger.forget(person: $0, in: dir) } }
    }

    /// Deletes what the coach knows about how a person thinks and their small talk: each file of the person and of
    /// the records they took in. The read in the coach's memory stays, hidden by the rule of `visibleCoachProfile`.
    @discardableResult
    private func forgetReads(of id: String) -> [String] {
        let ids = personaPeople.ids(of: id) + [id]
        let personas = PersonaStore(paths: paths), smallTalk = SmallTalkStore(paths: paths)
        for one in ids {
            personas.delete(one)
            smallTalk.delete(person: one)
        }
        return ids
    }

    /// The read is on again: the person's calls are due again for the persona step and for the small talk, so the
    /// old calls count.
    private func rereadCalls(of id: String) {
        let saved = personaPeople, dir = PersonaStore(paths: paths).directory
        let calls = Set(meetings.filter { PersonaReads.callsWith([$0], saved: saved)[id] != nil }.map(\.id))
        var ledger = PersonaLedger.load(from: dir)
        // Due, and older: they draw on the budget of older calls, never as new calls.
        ledger.markDue(calls)
        ledger.save(to: dir)
        let smallTalk = SmallTalkStore(paths: paths).directory
        whenNoStepRuns {
            var ledger = SmallTalkLedger.load(from: smallTalk)
            ledger.markDue(calls)
            ledger.save(to: smallTalk)
        }
    }

    /// A change of a ledger that a step keeps in memory while it runs: now when no step runs, else before the next
    /// run, which then follows at once.
    private func whenNoStepRuns(_ change: @escaping @Sendable () -> Void) {
        guard personasRunning else { return change() }
        peopleStepsWaiting.append(change)
        peopleStepsAgain = true
    }

    /// "Delete" on the People page: the person's read goes with them.
    func forgetPersona(named name: String) {
        if let id = personID(of: name) { forgetPersona(id) }
    }

    /// The steps about people (`PeopleSteps`), one after the other and never two at once: the persona step (new
    /// calls, older calls within the budget of `PersonaBudget`, the sentences, the archetypes), the small talk, and
    /// the reads. After the coach's run and at launch, each by `Duty`, never while a call is recorded, and only
    /// after the records have their people's ids. A run in work stops before its next request when a call starts or
    /// when the coach or the reads go off. A run asked for during a run follows it once.
    func runPeopleSteps() async {
        guard personasOn, !isRecording, PeopleSteps.duties.contains(where: mode.does) else { return }
        guard !personasRunning else { peopleStepsAgain = true; return }
        personasRunning = true
        defer { personasRunning = false }
        repeat {
            peopleStepsAgain = false
            // Made for each round: a round that follows a change of a model in Settings runs with the model of now.
            let models = services.peopleModels(key: { keychain.get($0) }, usage: usage)
            guard models.persona != nil || models.read != nil else {
                showReadRow(nil, offer: nil)
                break
            }
            if personaSince == 0, models.persona != nil, mode.does(.personas) { personaSince = Date().timeIntervalSince1970 }
            peopleRowsModels = peopleModelsNow
            let waiting = peopleStepsWaiting
            peopleStepsWaiting = []
            waiting.forEach { $0() }
            let mode = mode, owner = ownerName, records = meetings, facts = MeetingAnalyticsStore.shared.facts
            var setup = PeopleSteps.Setup(
                paths: paths, owner: owner, runs: { mode.does($0) }, on: { await MainActor.run { self.personasOn } }, persona: models.persona, read: models.read,
                usage: usage,
                personaSince: Date(timeIntervalSince1970: personaSince), referencesReady: peopleReferencesReady,
                smallTalkOn: { await MainActor.run { self.rememberSmallTalk } },
                isLive: { await MainActor.run { self.isRecording } },
                facts: { facts.facts(for: records, owner: owner) },
                saveRead: { name, brief in try await MainActor.run { try self.saveRead(brief, for: name) } })
            setup.callsPerRound = Self.personaCallsPerRun
            setup.readProgress = { step in await MainActor.run { self.personReadProgress = step } }
            let out = await PeopleSteps.run(setup)
            personReadProgress = nil
            // A row is shown only for the models of now: a model that changed during the round has a round of its own.
            let current = peopleRowsModels.map { $0 == peopleModelsNow } ?? false
            if let persona = out.persona { showFillRow(current ? persona.note : nil, offer: persona.offer) }
            if out.ran.contains(.reads) || models.read == nil {
                if current, case .wait(let wait)? = out.reads?.decision {
                    showReadRow(wait, offer: out.reads?.offer)
                } else {
                    showReadRow(nil, offer: nil)
                }
            }
            // Counts and a stop reason only, never words.
            out.lines.forEach { Log.info($0) }
            if out.changed { coachVersion += 1 }
        } while peopleStepsAgain && personasOn && !isRecording
        // A model changed during the last round and no round follows (a call started): the rows are priced for the
        // models of before, so they go until the next run.
        if let priced = peopleRowsModels, priced != peopleModelsNow {
            showFillRow(nil, offer: nil)
            showReadRow(nil, offer: nil)
            peopleRowsModels = nil
        }
        // No step runs now: what waited for the end of the run does not wait for a next run that may not come.
        let waiting = peopleStepsWaiting
        peopleStepsWaiting = []
        waiting.forEach { $0() }
    }

    /// A read of a person, saved through the one writer of the coach's memory.
    private func saveRead(_ brief: PersonBrief, for name: String) throws {
        let saved = personaPeople
        try changeCoachProfile { $0.setBrief(brief, for: name, people: saved) }
        coachVersion += 1
    }

    /// The row of the older calls and what its button holds, always together: a row with no line has no offer.
    /// A yes that waits for the end of a call goes with its row.
    private func showFillRow(_ note: String?, offer: YesOffer?) {
        personaFillNote = note
        personaFillOffer = note == nil ? nil : offer
        if note == nil, personaFillYes.waits { personaFillYes.drop() }
    }

    /// The row of the first round of the reads and what its button holds, always together.
    private func showReadRow(_ wait: PersonReadBacklog.Wait?, offer: YesOffer?) {
        personReadWait = wait
        personReadOffer = wait == nil ? nil : offer
        if wait == nil, personReadYes.waits { personReadYes.drop() }
    }

    /// A call ended: each yes that the owner gave during it is checked and saved now, as a click with no call is.
    /// With the reads off since the click, the yes is dropped.
    func yesAfterCall() {
        guard !isRecording else { return }
        let read = personReadYes.due(recording: false), fill = personaFillYes.due(recording: false)
        guard personasOn else { return }
        if let read { approvePersonRead(read) }
        if let fill { approvePersonaFill(fill) }
    }

    /// The owner's yes in Settings > Coach for the older calls that wait. `shown`: what the row offered. The yes is
    /// saved only when the models of now ask for no more; else the row says what they ask for, and nothing is saved.
    /// During a call the click is kept and nothing is read: the check is made when the call ends (`yesAfterCall`).
    func approvePersonaFill(_ shown: YesOffer) {
        let services = services
        guard let made = services.plan(for: .habits), hasKey(for: aiProvider) else { return }
        if personaFillYes.click(shown, recording: isRecording) { return }
        let people = services.plan(for: .people)
        let paths = paths, owner = ownerName, since = Date(timeIntervalSince1970: personaSince), models = peopleModelsNow
        // The row stays until the answer; its button goes, so one click is one yes.
        personaFillOffer = nil
        Task {
            let yes = await Task.detached(priority: .utility) {
                PersonaBacklog.approve(shown: shown, paths: paths, owner: owner, model: made.name, service: made.service, since: since,
                                       archetypePrice: people.map { PersonaFill.price(service: $0.service, model: $0.name).cost })
            }.value
            guard yes.saved else {
                // A later change of a model has its own answer.
                if models == peopleModelsNow { showFillRow(yes.note, offer: yes.offer) }
                return
            }
            showFillRow(nil, offer: nil)
            await runPeopleSteps()
        }
    }

    /// The models the people steps run with now: the habit pass and the reads (which also names the archetypes).
    private var peopleModelsNow: (habits: String, people: String) {
        let services = services
        return (services.model(for: .habits), services.model(for: .people))
    }

    /// Seconds a change of the People model waits before the reads are estimated again.
    static let peopleEstimateWait: TimeInterval = 0.5

    /// A model may have changed (a row of Settings > AI > Models, the Notes model of setup, the provider, or what a
    /// "Latest" choice asks for). The two rows of Settings > Coach name a price for the models of their run. When
    /// those are no longer the models of now, the rows go at once, before anything else here, so no button offers a
    /// yes for a model that is not the model of now: also while a run is in work, which is then followed by one
    /// with the models of now. The row of the older calls comes back with the next run, and the row of the reads
    /// names and prices the People model of now. Nothing is sent.
    ///
    /// A model field that is typed (OpenRouter) writes at each key: one estimate at a time, and a new change stops
    /// the one before and waits half a second, so the profile and the records are read once for the model that stays.
    func peopleModelsChanged() {
        let now = peopleModelsNow, priced = peopleRowsModels
        if let priced, priced == now { return }
        peopleEstimate?.cancel()
        peopleEstimate = nil
        showFillRow(nil, offer: nil)
        // The reads' row names the People model alone: it stays when only the model of the habit pass changed.
        if priced?.people != now.people { showReadRow(nil, offer: nil) }
        guard let priced else { return }
        if personasRunning {
            peopleStepsAgain = true
            return
        }
        peopleRowsModels = now
        guard priced.people != now.people else { return }
        // During a call the profile is not read for this: the row is gone, and the run after the call brings it back.
        guard personasOn, mode.does(.reads), peopleReferencesReady, !isRecording, let plan = services.plan(for: .people), hasKey(for: aiProvider) else { return }
        let paths = paths, owner = ownerName, records = meetings, facts = MeetingAnalyticsStore.shared.facts
        peopleEstimate = Task {
            try? await Task.sleep(for: .seconds(Self.peopleEstimateWait))
            guard !Task.isCancelled else { return }
            let state = await Task.detached(priority: .utility) {
                PersonReadBacklog.state(paths: paths, owner: owner, model: plan.name, service: plan.service, facts: facts.facts(for: records, owner: owner))
            }.value
            // A later change has its own answer.
            guard !Task.isCancelled, services.plan(for: .people)?.name == plan.name else { return }
            if case .wait(let wait) = state.decision {
                showReadRow(wait, offer: state.estimate.offer)
            } else {
                showReadRow(nil, offer: nil)
            }
        }
    }

    /// Whether the provider's key is there, or it needs none. Builds no client.
    private func hasKey(for provider: AIProvider) -> Bool {
        !provider.requiresKey || provider.key.map(hasKey) == true
    }

    /// The owner's yes in Settings > Coach to the first round of the reads. `shown`: what the row offered. The yes
    /// is saved only when the People model of now asks for no more; else the row says what it asks for, and nothing
    /// is saved. The run reads the ledger again before each save, so a yes during a run is not lost.
    /// During a call the click is kept and nothing is read (the estimate of now reads the coach's memory and every
    /// record): the check is made when the call ends (`yesAfterCall`), and the row says "After this call." meanwhile.
    func approvePersonRead(_ shown: YesOffer) {
        guard let plan = services.plan(for: .people) else { return }
        if personReadYes.click(shown, recording: isRecording) { return }
        let paths = paths, owner = ownerName, records = meetings, facts = MeetingAnalyticsStore.shared.facts
        // The row stays until the answer; its button goes, so one click is one yes.
        personReadOffer = nil
        Task {
            let yes = await Task.detached(priority: .utility) {
                PeopleSteps.approveReads(shown: shown, paths: paths, owner: owner, model: plan.name, service: plan.service, facts: facts.facts(for: records, owner: owner))
            }.value
            guard yes.saved else {
                // A later change of the model has its own answer.
                guard services.plan(for: .people)?.name == plan.name else { return }
                if case .wait(let wait) = yes.decision {
                    showReadRow(wait, offer: yes.offer)
                } else {
                    showReadRow(nil, offer: nil)
                }
                return
            }
            showReadRow(nil, offer: nil)
            await runPeopleSteps()
        }
    }

    // MARK: The cover

    /// The people of the call being recorded, by id: who speaks and who was invited.
    var livePeople: Set<String> {
        guard let r = meetings.first(where: isLive) else { return [] }
        let saved = personaPeople
        var names = Array(r.speakerNames.values) + r.attendees
        names += (r.invitees ?? []).compactMap(\.name)
        var ids = Set(names.compactMap { saved.id(of: $0).map(saved.canonical) })
        ids.formUnion((r.speakerPeople ?? [:]).values.map(saved.canonical))
        ids.formUnion((r.invitees ?? []).compactMap(\.personID).map(saved.canonical))
        return ids
    }

    /// Whether a person's read is covered now: while the owner shares the screen, or records a call with them. The
    /// owner's click opens it until the share or the call ends.
    func personaCovered(_ id: String?) -> Bool {
        guard PersonaCover.isCovered(person: id, recording: isRecording, callPeople: livePeople, sharing: ownerSharing) else { return false }
        return !shownCovered.contains(id ?? "")
    }

    /// Opens a covered read with one click.
    func uncover(_ id: String?) { shownCovered.insert(id ?? "") }

    /// Reads the call apps' share bars every few seconds, off the main thread. A click that opened a card holds only
    /// for the share or the call it was made in.
    func startShareWatch() {
        shareWatchOn = true
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
            // Only while there are reads to cover.
            // Also while the quick panel shows, which covers its chat during a share, and while a person's page
            // shows, which covers the person's phrases.
            guard let self, self.personasOn || self.askPanel?.isVisible == true || self.personPagesShown > 0 else { return }
            self.readShare()
            }
        }
    }

    /// A person's page shows. With the reads off the watch did not run, so the last value is old: read it now.
    func personPageAppeared() {
        personPagesShown += 1
        if shareWatchOn, !personasOn { readShare() }
    }

    func personPageGone() { personPagesShown = max(0, personPagesShown - 1) }

    /// An open of the quick panel. When the watch did not run while the panel was hidden, the last value is old:
    /// the panel stays covered until a read made now answers.
    func shareCheckForPanel() {
        let permission = CGPreflightScreenCaptureAccess()
        if sharePermission != permission { sharePermission = permission }
        guard !personasOn, permission else { return }
        shareReadSinceOpen = false
        readShare()
    }

    /// One read of the call apps' share bars, off the main thread.
    func readShare() {
            DispatchQueue.global(qos: .utility).async {
                // With no Screen Recording permission the titles of other apps cannot be read: not known.
                let own = ProcessInfo.processInfo.processIdentifier
                let sharing: Bool? = CGPreflightScreenCaptureAccess()
                    ? OwnerShare.isSharing((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                        .filter { ($0[kCGWindowOwnerPID as String] as? Int32) != own }
                        .map { (owner: $0[kCGWindowOwnerName as String] as? String ?? "", title: $0[kCGWindowName as String] as? String) })
                    : nil
                Task { @MainActor in
                    // A card opened before a share or a call is covered again when one starts.
                    if sharing == true, self.ownerSharing != true { self.shownCovered = [] }
                    if self.isRecording, !self.coverWasRecording { self.shownCovered = [] }
                    self.coverWasRecording = self.isRecording
                    if self.ownerSharing != sharing { self.ownerSharing = sharing }
                    if sharing != true, !self.isRecording, !self.shownCovered.isEmpty { self.shownCovered = [] }
                    let permission = sharing != nil
                    if self.sharePermission != permission { self.sharePermission = permission }
                    if !self.shareReadSinceOpen { self.shareReadSinceOpen = true }
                }
            }
    }
}
