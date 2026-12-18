import Foundation

/// How many requests of the reads are out at the same time, and what each answer changes. Pure: the run asks it
/// before a start and tells it each answer, in the order the answers arrive.
struct PersonReadLane: Equatable, Sendable {
    enum Answer: Equatable, Sendable {
        /// A reply came, with a read or with no point to show.
        case reply
        case failed
        /// The provider had no room now ("too many requests", "overloaded"): no failure of the person.
        case busy
        /// A call started or the switch went off while the request was out.
        case cancelled
    }

    private(set) var width: Int
    /// The people whose requests are out.
    private(set) var flying: Set<String> = []
    /// The failures with no reply between them, in the order of the answers.
    private(set) var failures = 0
    /// The people whom the provider had no room for, in the order of their answers: tried again once.
    private var again: [String] = []
    private var wasBusy: Set<String> = []

    init(width: Int) { self.width = max(1, width) }

    /// The provider does not answer: no new request starts, and the ones that are out may end. A reply of one of
    /// them does not start the run again.
    private(set) var ended = false

    var mayStart: Bool { !ended && flying.count < width }

    /// The person to try again before the next person: only after the others that were out ended.
    var nextAgain: String? { flying.isEmpty ? again.first : nil }

    mutating func start(_ person: String) {
        drop(person)
        flying.insert(person)
    }

    /// The person is not tried again in this run after all.
    mutating func drop(_ person: String) { again.removeAll { $0 == person } }

    /// True when the person is tried again in this run.
    @discardableResult
    mutating func land(_ person: String, _ answer: Answer) -> Bool {
        flying.remove(person)
        switch answer {
        case .reply: failures = 0
        case .failed: fail()
        case .cancelled: break
        case .busy:
            // Three at once were too many for this provider now: one at a time for the rest of the run.
            width = 1
            guard wasBusy.insert(person).inserted else { return false }
            again.append(person)
            return true
        }
        return false
    }

    /// A read that came and could not be saved.
    mutating func fail() {
        failures += 1
        if failures >= PersonReadRun.failuresInARow { ended = true }
    }
}
