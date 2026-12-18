import MossadCore
import SwiftUI

/// What the person page's Overview shows, made off the main thread: the page of one person from the files of now,
/// and the signature phrases of every person from one count in the background.
@MainActor
final class PersonPageModel: ObservableObject {
    static let shared = PersonPageModel()

    /// Rises when a count of the phrases ended: the page that shows is made again with its part of it.
    @Published private(set) var phrasesVersion = 0
    /// Rises when a click of the owner on the page was saved, or could not be.
    @Published private(set) var edits = 0

    private var phrases: [String: [SignaturePhrase]] = [:]
    private var count = PersonPhraseCount()

    /// What the page of this name is made from: it is made again only when one of these changes.
    func inputs(name: String, smallTalk: Bool, _ controller: AppController) -> PersonPageInputs {
        PersonPageInputs(person: controller.personID(of: name), name: name, records: controller.meetingsVersion, people: controller.peopleStamp,
                         coach: controller.coachVersion, reads: controller.personasOn, smallTalk: smallTalk, phrases: phrasesVersion, edits: edits)
    }

    /// The page of a person, with the phrases of the last count. Nil for an id that is no live person.
    func page(of id: String, _ controller: AppController) async -> PersonPageData? {
        let records = controller.meetings, owner = controller.ownerName, paths = controller.paths, personas = controller.personasOn
        // Never nil: nil would count the phrases of every meeting for this one page.
        let kept = phrases[id] ?? []
        return await Task.detached(priority: .userInitiated) {
            ChatTools(records: records, owner: owner, paths: paths, personaTraits: personas).personPage(id, phrases: kept)
        }.value
    }

    /// Counts the phrases of all people when the records or the people changed since the last count: one count at
    /// a time, and none while a call records (`PersonPhraseCount`).
    func countPhrases(_ controller: AppController) {
        guard controller.meetingsLoaded else { return }
        let stamp = PersonPhraseCount.Stamp(records: controller.meetingsVersion, people: controller.peopleStamp)
        guard count.start(stamp, recording: controller.isRecording) else { return }
        let records = controller.meetings, owner = controller.ownerName, paths = controller.paths, personas = controller.personasOn
        Task {
            let counted = await Task.detached(priority: .utility) {
                ChatTools(records: records, owner: owner, paths: paths, personaTraits: personas).signaturePhrases()
            }.value
            phrases = counted
            count.finish()
            phrasesVersion = count.generation
        }
    }

    func edited() { edits += 1 }
}
