import Foundation
import MossadCore

extension AppController {
    /// How far back the coach starts when it is turned on, so it has some history to build on.
    static let coachBackfillDays = 14.0

    func turnOnCoach() {
        if coachSince == 0 { coachSince = Date().addingTimeInterval(-Self.coachBackfillDays * 86_400).timeIntervalSince1970 }
        runCoach()
    }

    var coachProfile: CoachProfile {
        // An answer to a card that is on its way to the disk is in it.
        Self.answerWriter.sync {}
        return (try? CoachProfile.load(from: paths.coach)) ?? CoachProfile()
    }

    /// Loads the profile, changes it, and saves it. A profile that cannot be read throws, and nothing is saved:
    /// an empty profile saved in its place would be the end of the coach's memory. Each change of the memory
    /// from the app goes through here, on the main actor, one after the other: two writers that read at the
    /// same time would save over each other. A change that changes nothing writes nothing. True when it saved.
    @discardableResult
    func changeCoachProfile(_ change: (inout CoachProfile) -> Void) throws -> Bool {
        Self.answerWriter.sync {}
        var profile = try CoachProfile.load(from: paths.coach)
        let before = profile
        change(&profile)
        guard profile != before else { return false }
        try profile.save(to: paths.coach)
        return true
    }

    func coachReview(_ callID: String) -> CoachReview? { CoachReview.load(in: paths.callDirectory(callID)) }

    /// Takes a meeting that is gone out of the coach's memory: its lines, its moments, its results on the focus,
    /// and its open questions. Through the one writer of the memory, like each other change from the app: on a
    /// thread of its own it could save an older copy over the owner's answer to a focus or a question.
    func forgetCoaching(of callID: String) {
        do {
            if try changeCoachProfile({ $0.forget(callID: callID) }) { coachVersion += 1 }
        } catch {
            Log.error("The coach's memory still has \(callID): \(error)")
        }
    }

    /// Reviews the calls that are due, one at a time, then sends the weekly email when it is due.
    func runCoach() {
        guard mode.does(.coach) else { return }
        guard coachEnabled, !coaching, let llm = languageModel(for: .coach) else { return }
        coaching = true
        linkCoachPeople()
        let runner = CoachRunner(paths: paths, coach: LLMCoach(llm: llm, ownerName: ownerName, people: { [paths] in CoachPeople.read(paths: paths) }), owner: ownerName,
                                 since: Date(timeIntervalSince1970: coachSince),
                                 titles: { [paths, library] in Self.titleLines(for: $0, paths: paths, library: library) }, facts: MeetingAnalyticsStore.shared.facts)
        Task {
            await runner.run { _ in await MainActor.run { self.coachVersion += 1 } }
            await runPeopleSteps()
            await writeOwnerRead()
            coaching = false
            syncNow()
            await sendCoachEmail()
        }
    }

    /// The owner's own read, when it is due: how other people can best work with them, and only while the owner has
    /// no card yet, which replaces it. A read of another person is `PersonReadRun`'s, in `runPeopleSteps`.
    func writeOwnerRead() async {
        guard coachEnabled, mode.does(.coach) else { return }
        await writePersonBriefs(PersonBriefWriter.due(profile: coachProfile, records: meetings, owner: ownerName, saved: shownCoachPeople)
            .filter { persona(of: $0)?.card == nil })
    }

    /// The owner's read; the profile is read fresh before the save because a review may have changed it meanwhile.
    /// Any other name is passed over: no path writes a read of another person in the older form.
    func writePersonBriefs(_ names: [String]) async {
        let names = names.filter { $0 == ownerName }
        guard !names.isEmpty, let llm = languageModel(for: .coach) else { return }
        let writer = PersonBriefWriter(llm: llm, ownerName: ownerName), records = meetings
        var written = 0
        for name in names {
            do {
                let saved = shownCoachPeople
                let brief = try await writer.brief(for: name, records: records, profile: coachProfile, saved: saved)
                // With the person: under the name of now, with the note an earlier name had.
                try changeCoachProfile { $0.setBrief(brief, for: name, people: saved) }
                coachVersion += 1
                written += 1
            } catch {
                Log.error("The coach's read on the owner failed: \(error)")
            }
        }
        guard written > 0 else { return }
        Log.info("The coach updated its read on the owner")
        syncNow()
    }

    /// Once: the coach's first questions, from the last 30 days of calls.
    func runQuestionPass() {
        guard coachEnabled, !UserDefaults.standard.bool(forKey: "coachQuestionPass2026"), let llm = languageModel(for: .coach) else { return }
        UserDefaults.standard.set(true, forKey: "coachQuestionPass2026")
        let pass = CoachQuestionPass(llm: llm, ownerName: ownerName), records = meetings, paths = paths
        Task {
            do {
                var profile = try CoachProfile.load(from: paths.coach)
                let questions = try await pass.questions(records: records, profile: profile)
                // Another review may have saved the profile meanwhile.
                profile = try CoachProfile.load(from: paths.coach)
                profile.ask(questions)
                try profile.save(to: paths.coach)
                Log.info("The coach has \(questions.count) questions for you")
                coachVersion += 1
                syncNow()
            } catch {
                Log.error("The coach's first questions failed: \(error)")
                UserDefaults.standard.set(false, forKey: "coachQuestionPass2026")
            }
        }
    }

    /// `now` sends the last period's email even when it was sent already.
    func sendCoachEmail(_ kind: CoachEmailKind? = nil, now: Bool = false) async {
        guard mode.does(.weeklyMail), coachEnabled, let to = coachEmailTo.nonEmpty, coachEmailFrom.nonEmpty != nil,
              let llm = languageModel(for: .coach), let secret = keychain.get(mailProvider.key) else { return }
        let mailer = mailSettings.mailer(mailProvider, secret: secret), writer = LLMDigestWriter(llm: llm)
        if (kind == nil && coachEmailEnabled) || kind == .weekly {
            let last = now || coachLastEmail == 0 ? nil : Date(timeIntervalSince1970: coachLastEmail)
            if let sent = await WeeklyEmail.sendIfDue(kind: .weekly, paths: paths, owner: ownerName, to: to, lastSent: last, writer: writer, mailer: mailer) {
                coachLastEmail = sent.timeIntervalSince1970
            }
        }
        if (kind == nil && coachMonthlyEmail) || kind == .monthly {
            let last = now || coachLastMonthEmail == 0 ? nil : Date(timeIntervalSince1970: coachLastMonthEmail)
            if let sent = await WeeklyEmail.sendIfDue(kind: .monthly, paths: paths, owner: ownerName, to: to, lastSent: last, writer: writer, mailer: mailer) {
                coachLastMonthEmail = sent.timeIntervalSince1970
            }
        }
    }
}

extension AppController {
    /// Saves a 👍 or 👎 on one point. A note goes to the coach as a reply, so it can learn from it.
    func rateCoachPoint(callID: String, point: CoachPoint, agree: Bool, note: String?) async throws {
        let dir = paths.callDirectory(callID)
        guard var review = CoachReview.load(in: dir), let record = try? CallRecord.load(from: dir) else { return }
        let feedback = CoachFeedback(agree: agree, note: note?.nonEmpty)
        review.feedback[point.title] = feedback
        try review.save(in: dir)
        try changeCoachProfile { profile in
            profile.remember(feedback, on: point, callID: callID, title: record.title)
        }
        coachVersion += 1
        syncNow()
        if let note = feedback.note {
            try await replyToCoach(callID: callID, message: "About your point “\(point.title)”: \(note)")
        }
    }

    /// Sends a reply to the coach about one review; the answer joins the review's thread, and any new
    /// guidance joins the profile.
    func replyToCoach(callID: String, message: String) async throws {
        guard let llm = languageModel(for: .coach) else { throw MissingAPIKey(service: aiProvider.displayName) }
        let dir = paths.callDirectory(callID)
        guard let review = CoachReview.load(in: dir), let record = try? CallRecord.load(from: dir) else { return }
        let answer = try await UsageContext.$callID.withValue(callID) {
            try await CoachResponder(llm: llm, ownerName: ownerName).respond(to: message, review: review, record: record, profile: coachProfile)
        }
        // Read again: a rating may have landed while the coach answered.
        var latest = CoachReview.load(in: dir) ?? review
        latest.thread += [ChatMessage(role: .user, text: message), ChatMessage(role: .assistant, text: answer.reply)]
        try latest.save(in: dir)
        try changeCoachProfile { profile in
            profile.updateGuidance(add: answer.add, remove: answer.remove, at: Date())
            profile.updateFacts(add: answer.addFacts, remove: answer.removeFacts)
        }
        coachVersion += 1
        syncNow()
    }

    func acceptFocus(_ id: UUID, plan: String?) {
        do {
            try changeCoachProfile { profile in
                profile.acceptFocus(id, plan: plan, at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    func answerQuestion(_ id: UUID, _ status: CoachQuestion.Status, note: String?) {
        do {
            try changeCoachProfile { profile in
                profile.answer(id, status, note: note, at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    /// "Take it up again" on an ended or learned goal.
    func resumeFocus(_ id: UUID) {
        do {
            try changeCoachProfile { profile in
                profile.resumeFocus(id, at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    /// The owner says the goal is learned.
    func learnFocus(_ id: UUID) {
        do {
            try changeCoachProfile { profile in
                profile.learnFocus(id, at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    func dismissFocus(_ id: UUID) {
        do {
            try changeCoachProfile { profile in
                profile.dismissFocus(id, at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    func setCoachVoice(_ voice: CoachVoice) {
        do {
            try changeCoachProfile { profile in
                profile.voice = voice
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    /// Deletes this call's review and runs the coach, which reviews it again in the current format.
    func reviewAgain(_ callID: String) {
        try? FileManager.default.removeItem(at: paths.callDirectory(callID).appendingPathComponent(CoachReview.fileName))
        CoachRunner.forget(callID, paths: paths)
        coachVersion += 1
        runCoach()
    }

    func addCoachFact(_ kind: CoachFact.Kind, _ text: String) {
        do {
            try changeCoachProfile { profile in
                profile.updateFacts(add: [CoachFact(kind: kind, text: text)], remove: [])
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    func removeCoachFact(_ text: String) {
        do {
            try changeCoachProfile { profile in
                profile.updateFacts(add: [], remove: [text])
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }

    func removeCoachGuidance(_ text: String) {
        do {
            try changeCoachProfile { profile in
                profile.updateGuidance(add: [], remove: [text], at: Date())
            }
        } catch { Log.error("Saving the coach's memory failed: \(error)") }
        coachVersion += 1
        syncNow()
    }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}
