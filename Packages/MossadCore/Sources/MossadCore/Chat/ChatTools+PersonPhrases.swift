import Foundation

extension ChatTools {
    /// The signature phrases of every person, by the person id of now, from one count of the records: what
    /// `personPage` counts for one person when the caller keeps none. The app counts once in the background and
    /// gives each page its part.
    public func signaturePhrases(now: Date? = nil) -> [String: [SignaturePhrase]] {
        SignaturePhrases.compute(records: records, saved: coachPeople, owner: owner, names: phraseNames, now: now ?? self.now)
    }
}
