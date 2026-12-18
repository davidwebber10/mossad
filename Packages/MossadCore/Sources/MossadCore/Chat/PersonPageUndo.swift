import Foundation

/// "Not right" on the person page costs words for good, so it waits: the part is hidden at once, one line offers
/// Undo, and an edit is saved when its wait runs out or when its page goes away first (another person, a rename, the
/// window's close: the line with Undo is gone, and the click was made). An edit that waits lives in the page alone:
/// Undo drops it, and so does a quit of the app in that time, and nothing was saved. Pure: the caller gives the clock.
public struct PersonPageUndo: Equatable, Sendable {
    /// Seconds from the click to the save.
    public static let wait: TimeInterval = 6

    struct Waiting: Equatable, Sendable {
        var edit: PersonPageEdit
        var since: Date
    }

    /// What a point of the read shows while an edit waits.
    public enum PointState: Equatable, Sendable {
        case shown
        /// "Marked not right. Undo" in its place.
        case marked
        /// An advice point that rests on a marked point: it goes with it.
        case hidden
    }

    private var waiting: [Waiting] = []

    public init() {}

    /// The edits that wait before they are saved. Every other click of the page is saved at once.
    public static func waits(_ edit: PersonPageEdit) -> Bool {
        switch edit {
        case .notRight, .archetypeRefused: true
        case .archetypeRenamed, .askedAbout, .deletedFact: false
        }
    }

    public var isEmpty: Bool { waiting.isEmpty }

    /// When the first wait runs out.
    public var next: Date? { waiting.map(\.since).min().map { $0.addingTimeInterval(Self.wait) } }

    public func holds(_ edit: PersonPageEdit) -> Bool { waiting.contains { $0.edit == edit } }

    /// The click. True when the edit waits now; false for an edit that never waits. A second click on the same
    /// thing keeps the first time.
    @discardableResult
    public mutating func mark(_ edit: PersonPageEdit, at now: Date) -> Bool {
        guard Self.waits(edit) else { return false }
        if !holds(edit) { waiting.append(Waiting(edit: edit, since: now)) }
        return true
    }

    /// Undo: the edit is gone and is never saved. False when it did not wait.
    @discardableResult
    public mutating func undo(_ edit: PersonPageEdit) -> Bool {
        guard holds(edit) else { return false }
        waiting.removeAll { $0.edit == edit }
        return true
    }

    /// The edits whose wait ran out, in the order of the clicks. They leave: each is given once, to save.
    public mutating func due(at now: Date) -> [PersonPageEdit] {
        let out = waiting.filter { now.timeIntervalSince($0.since) >= Self.wait }.map(\.edit)
        waiting.removeAll { out.contains($0.edit) }
        return out
    }

    /// The page closed: every edit that still waits, in the order of the clicks. They leave: each is given once, to
    /// save. One that Undo took back is not among them.
    public mutating func closed() -> [PersonPageEdit] {
        let out = waiting.map(\.edit)
        waiting = []
        return out
    }

    // MARK: What the page hides meanwhile

    public var archetypeMarked: Bool { holds(.archetypeRefused) }

    public func headlineMarked(in read: PersonBrief) -> Bool {
        holds(.notRight(point: PersonBrief.Point.id(of: read.headline)))
    }

    /// By the rule of the save (`CoachProfile.notRight`): the point goes, with each advice point that rests on it.
    public func state(of point: PersonBrief.Point, in read: PersonBrief) -> PointState {
        if holds(.notRight(point: PersonPageData.id(of: point))) { return .marked }
        if let base = point.restsOn, holds(.notRight(point: base)) { return .hidden }
        return .shown
    }
}
