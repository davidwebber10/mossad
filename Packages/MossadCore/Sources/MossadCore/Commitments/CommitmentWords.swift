import Foundation

/// The words of a task, one rule for the Mac, the iPhone, and an export.
extension Commitment {
    /// Whole days past the due date.
    public func lateDays(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let due else { return 0 }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// "15 days late", "Today", "Tomorrow", "Fri, Nov 8"; nil without a date or once done.
    public func dueWords(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let due, done == nil else { return nil }
        switch status(now: now, calendar: calendar) {
        case .overdue:
            let days = lateDays(now: now, calendar: calendar)
            return days == 1 ? "1 day late" : "\(days) days late"
        case .dueToday: return "Today"
        default:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            return calendar.startOfDay(for: due) == tomorrow ? "Tomorrow" : due.formatted(Self.style(calendar).weekday(.abbreviated).month(.abbreviated).day())
        }
    }

    /// "Weekly 1:1, Oct 21", or "Added Oct 21" for one added by hand.
    public func sourceWords(calendar: Calendar = .current) -> String {
        let day = (callTitle == nil ? created : madeAt).formatted(Self.style(calendar).month(.abbreviated).day())
        return callTitle.map { "\($0), \(day)" } ?? "Added \(day)"
    }

    /// The row's second line: whom it is for, then where it came from. Empty when neither shows.
    public func detailWords(showPerson: Bool, showSource: Bool, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if showPerson, let to { parts.append(to) }
        if showSource { parts.append(sourceWords(calendar: calendar)) }
        return parts.joined(separator: " · ")
    }

    /// "Done Dec 3"; nil while open.
    public func doneWords(calendar: Calendar = .current) -> String? {
        done.map { "Done \($0.formatted(Self.style(calendar).month(.abbreviated).day()))" }
    }

    private static func style(_ calendar: Calendar) -> Date.FormatStyle {
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        style.locale = .current
        return style
    }
}

/// The tasks with no date for one person, most first; the ones with no one named come last.
public struct CommitmentPersonGroup: Identifiable, Sendable {
    public let name: String?
    public let items: [Commitment]
    public var id: String { name ?? "" }

    public init(name: String?, items: [Commitment]) {
        self.name = name
        self.items = items
    }

    public static func make(_ list: [Commitment]) -> [CommitmentPersonGroup] {
        var order: [String] = []
        var byKey: [String: (name: String?, items: [Commitment])] = [:]
        for c in list {
            let trimmed = c.to?.trimmingCharacters(in: .whitespaces)
            let name = trimmed?.isEmpty == false ? trimmed : nil
            let key = name?.lowercased() ?? ""
            if byKey[key] == nil { order.append(key); byKey[key] = (name, []) }
            byKey[key]?.items.append(c)
        }
        return order.compactMap { byKey[$0].map { CommitmentPersonGroup(name: $0.name, items: $0.items) } }
            .sorted { a, b in
                if (a.name == nil) != (b.name == nil) { return b.name == nil }
                if a.items.count != b.items.count { return a.items.count > b.items.count }
                return (a.name ?? "").localizedCompare(b.name ?? "") == .orderedAscending
            }
    }
}
