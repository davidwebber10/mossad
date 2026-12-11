import Foundation

extension CallRecord {
    /// Hides the sensitive numbers in a record that was made without the filter: its transcript and all that was
    /// written from it. True when something was hidden.
    @discardableResult
    mutating func hideNumbers() -> Bool {
        let before = self
        utterances = SensitiveNumbers.hide(utterances).utterances
        meUtterances = meUtterances.map { SensitiveNumbers.hide($0).utterances }
        themUtterances = themUtterances.map { SensitiveNumbers.hide($0).utterances }
        func hide(_ text: inout String) { text = SensitiveNumbers.hide(text).text }
        if summary != nil { hide(&summary!) }
        for i in topics.indices {
            hide(&topics[i].title)
            hide(&topics[i].summary)
        }
        for i in actionItems.indices { hide(&actionItems[i].task) }
        for i in decisions.indices { hide(&decisions[i].text) }
        return self != before
    }
}
