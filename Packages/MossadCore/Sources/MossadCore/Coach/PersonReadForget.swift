import Foundation

extension CoachProfile {
    /// The proof that a read's points keep of these meetings goes: a pointer to a line of a meeting that is deleted
    /// or left this profile opens nothing. The words of a point stay, and a point stands on one call fewer for each
    /// meeting that held one of its moments. It can run twice.
    mutating func forgetReadMoments(of calls: Set<String>) {
        guard !calls.isEmpty else { return }
        for (name, note) in people {
            guard var brief = note.brief else { continue }
            brief.headlineMoments = brief.headlineMoments?.filter { !calls.contains($0.callID) }
            for s in brief.sections.indices {
                for p in brief.sections[s].points.indices {
                    var point = brief.sections[s].points[p]
                    if let id = point.callID, calls.contains(id) { point.callID = nil }
                    if let moments = point.moments {
                        let gone = Set(moments.map(\.callID)).intersection(calls).count
                        if gone > 0 {
                            point.moments = moments.filter { !calls.contains($0.callID) }
                            point.calls = point.calls.map { max(0, $0 - gone) }
                            point.callID = point.callID ?? point.moments?.first?.callID
                        }
                    }
                    brief.sections[s].points[p] = point
                }
            }
            if brief != note.brief { people[name]?.brief = brief }
        }
    }
}

extension PersonReadLedger {
    /// A person who is gone for good (deleted, or made only by a meeting that moved): the ledger keeps no line of
    /// them, of the reads or of the portraits. A person whose "Keep a read" is off keeps theirs, so a switch off
    /// and on asks for no new try.
    public static func forget(person id: String, in dir: URL) {
        var ledger = load(from: dir)
        let read = ledger.people.removeValue(forKey: id) != nil
        let portrait = ledger.portraits?.people.removeValue(forKey: id) != nil
        guard read || portrait else { return }
        if ledger.portraits?.isEmpty == true { ledger.portraits = nil }
        ledger.save(to: dir)
    }
}
