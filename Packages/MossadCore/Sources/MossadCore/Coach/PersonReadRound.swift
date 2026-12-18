import Foundation

/// Where the first round of the reads is, as the ledger says it: what a person over the bar with no read waits for.
public enum PersonReadRound: Equatable, Sendable {
    /// The first round is not done and has no yes that the run can use: the owner's yes in Settings > Coach.
    case needsYes
    /// The run writes the reads: the round has its yes, or it is done.
    case writes
}

extension PersonReadLedger {
    /// `model`: the People model of now, when the caller knows it: a yes is for one model. Nil does not compare.
    /// The same test of a yes as `PersonReadBacklog.decide`: its 30 days, its model, and what is left of it.
    public func round(model: String?, now: Date) -> PersonReadRound {
        if firstRoundDone { return .writes }
        guard let yes = approval, now.timeIntervalSince(yes.date) < PersonReadBacklog.approvalDays * 86_400, model.map({ $0 == yes.model }) ?? true else { return .needsYes }
        if let people = yes.people { return people > 0 ? .writes : .needsYes }
        guard let cap = yes.cap else { return .writes }
        return ((cap - spent) * 10_000).rounded(.down) / 10_000 > 0 ? .writes : .needsYes
    }

    /// The person's last request failed and its next try waits (`PersonReadBacklog.retryHours`): the read waits for
    /// that try, not for a yes. After `maxFailures` in a row the person waits for more calls, which is another line.
    public func triesAgain(person id: String, now: Date) -> Bool {
        guard let last = people[id], last.result == .failed, (last.failures ?? 1) < PersonReadBacklog.maxFailures else { return false }
        return now.timeIntervalSince(last.date) < PersonReadBacklog.retryHours * 3600
    }
}
