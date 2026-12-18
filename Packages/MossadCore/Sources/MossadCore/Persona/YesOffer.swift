import Foundation

/// What a yes button of Settings > Coach offered when the owner clicked it: the model, for how many, and how much.
/// The button holds it, and the yes is saved only when the offer of now asks for no more (`approves`): a model that
/// changed after the row was drawn, or a round that grew, prices the row again and saves nothing.
public struct YesOffer: Equatable, Sendable {
    public var model: String
    /// The people of the reads' row, or the older calls of their row.
    public var count: Int
    /// The dollars on the button. Nil when the button names none: no cost, or a price that is not known.
    public var dollars: Double?
    /// The row said that the model costs nothing.
    public var free: Bool

    public init(model: String, count: Int, dollars: Double?, free: Bool) {
        self.model = model
        self.count = count
        self.dollars = dollars
        self.free = free
    }

    /// Whether a yes to this offer is a yes to the offer of now: the same model, no more people or calls, and no
    /// more dollars. A button with dollars is no yes to a price that is not known, and the other way round.
    public func approves(_ now: YesOffer) -> Bool {
        guard model == now.model, free == now.free, now.count <= count else { return false }
        switch (dollars, now.dollars) {
        case (nil, nil): return true
        case (let shown?, let asked?): return asked <= shown + 0.000_001
        default: return false
        }
    }
}
