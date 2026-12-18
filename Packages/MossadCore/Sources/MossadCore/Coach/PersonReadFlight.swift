import Foundation

/// The money of the requests of the reads that are out at the same time. A request starts, and a reply that was cut
/// off gets its second try, only when it fits in its cap beside the worst cost of every other request that is out:
/// three requests that each fit alone never pass the cap together. With nobody else out, each test is the one of a
/// run with one request at a time.
actor PersonReadFlight {
    /// The worst cost of the request of each person who is out.
    private var worst: [String: Double] = [:]
    /// What is left of the first round's yes at the start of the run. Nil: no dollar limit.
    private let dollars: Double?
    /// The dollars of the run so far, for the second try: a start is told them, read once before its person.
    private let spent: @Sendable () -> Double
    /// The rewrites: their room and the run's dollars when the first of the ones now out started, and the
    /// rewrites that started since. The ledger's room of now is not asked while one is out: it has the ones that
    /// came back and not the ones that are out.
    private var room = PersonReadBacklog.Room.unlimited
    private var base = 0.0
    private var started = 0

    init(dollars: Double?, spent: @escaping @Sendable () -> Double) {
        self.dollars = dollars
        self.spent = spent
    }

    /// The requests that are out.
    var out: Int { worst.count }

    private func others(_ person: String) -> Double { worst.reduce(0) { $0 + ($1.key == person ? 0 : $1.value) } }

    private func fitsFirst(_ person: String, _ full: Double, spent: Double) -> Bool {
        guard let dollars else { return true }
        return spent + others(person) + full <= dollars + PersonReadRun.roomSlack
    }

    /// A request of the first round. `full`: the room that the test before a request asks for
    /// (`PersonReadBacklog.capCost`). `spent`: the dollars of the run so far. False: it does not fit now, and
    /// nothing is kept for it.
    func startFirst(_ person: String, full: Double, worst cost: Double, spent: Double) -> Bool {
        guard fitsFirst(person, full, spent: spent) else { return false }
        worst[person] = cost
        return true
    }

    /// A read outside the first round. `cost`: its estimate. `room`: what the ledger gives the rewrites now.
    func startRewrite(_ person: String, cost: Double, worst most: Double, room now: PersonReadBacklog.Room, spent: Double) -> Bool {
        if worst.isEmpty { (room, base, started) = (now, spent, 0) }
        let fits = switch room {
        case .unlimited: true
        case .dollars(let left): max(0, spent - base) + others(person) + cost <= left
        case .people(let left): started < left
        }
        guard fits else { return false }
        worst[person] = most
        started += 1
        return true
    }

    /// Whether one more request of a person who is out fits, after a reply that was cut off and billed.
    func secondTry(_ person: String, full: Double, first: Bool) -> Bool {
        if first { return fitsFirst(person, full, spent: spent()) }
        return switch room {
        case .unlimited, .people: true
        case .dollars(let left): max(0, spent() - base) + others(person) + full <= left
        }
    }

    /// The answer of a person came: the request keeps nothing of the cap any more. What it cost is in `spent`.
    func land(_ person: String) { worst[person] = nil }
}
