import Foundation
import Network

/// What the system says about the network now. A constrained path is one the owner marked to save data (Low Data
/// Mode on a hotspot or a metered network): optional traffic, such as the live transcript's audio streams, stays off it.
public final class NetworkPath: @unchecked Sendable {
    public static let shared = NetworkPath()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var constrained = false
    private var expensive = false
    private var shape: Shape?

    /// What of a path says that the route changed: whether it is usable, and its interfaces (a VPN adds or takes
    /// away one). A change renews the owner server's session (`ServerSessions`), so a connection that a VPN's
    /// gateway blocked is not used again after the VPN went off.
    public struct Shape: Equatable, Sendable {
        public var satisfied: Bool
        public var interfaces: [String]

        public init(satisfied: Bool, interfaces: [String]) {
            self.satisfied = satisfied
            self.interfaces = interfaces.sorted()
        }

        /// The first reading is no change; a reading with the same shape is none either.
        public static func renews(from old: Shape?, to new: Shape) -> Bool {
            old.map { $0 != new } ?? false
        }
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let next = Shape(satisfied: path.status == .satisfied, interfaces: path.availableInterfaces.map(\.name))
            let renews = self.lock.withLock {
                self.constrained = path.isConstrained
                self.expensive = path.isExpensive
                defer { self.shape = next }
                return Shape.renews(from: self.shape, to: next)
            }
            if renews { ServerSessions.shared.renew(because: "a change of the network") }
        }
        monitor.start(queue: DispatchQueue(label: "com.dwebber.mossad.network-path", qos: .utility))
    }

    public var isConstrained: Bool { lock.withLock { constrained } }
    public var isExpensive: Bool { lock.withLock { expensive } }
}
