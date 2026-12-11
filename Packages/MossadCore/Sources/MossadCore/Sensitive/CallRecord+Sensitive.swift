import Foundation

extension CallRecord {
    /// Hides the sensitive numbers in a record that was made without the filter: its transcript and all that was
    /// written from it. True when something was hidden.
    @discardableResult
    mutating func hideNumbers() -> Bool {
        let before = self
        utterances = SensitiveNumbers.hide(utterances).utterances
        let tracks = SensitiveNumbers.hide([Track.me: meUtterances, .them: themUtterances].compactMapValues { $0 }).tracks
        (meUtterances, themUtterances) = (tracks[.me], tracks[.them])
        func hide(_ text: inout String) { text = SensitiveNumbers.hide(text).text }
        func hide(_ text: inout String?) { text = text.map { SensitiveNumbers.hide($0).text } }
        hide(&summary)
        hide(&headline)
        hide(&generatedTitle)
        if var notes = gemini {
            hide(&notes.notes)
            gemini = notes
        }
        if var shown = screens {
            for i in shown.indices { hide(&shown[i].text) }
            screens = shown
        }
        for i in topics.indices {
            hide(&topics[i].title)
            hide(&topics[i].summary)
        }
        for i in actionItems.indices { hide(&actionItems[i].task) }
        for i in decisions.indices { hide(&decisions[i].text) }
        return self != before
    }
}
