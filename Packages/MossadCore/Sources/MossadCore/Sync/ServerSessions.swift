import Foundation

/// The one URL session of every call to the owner's server (sync, the backup, share links, the config). A network
/// that blocked the server can leave a pooled connection (HTTP/2 or HTTP/3) that keeps the block after the network
/// changed, until the process ends. A block (`ServerError.networkBlocked`) and a change of the network's interfaces
/// make a new session, so the next call opens a new connection.
public final class ServerSessions: @unchecked Sendable {
    public static let shared = ServerSessions()

    private let lock = NSLock()
    private let make: @Sendable () -> URLSession
    private var session: URLSession

    public init(make: @escaping @Sendable () -> URLSession = { URLSession(configuration: .default) }) {
        self.make = make
        session = make()
    }

    /// A session that is always the one given, for a test's stub.
    public convenience init(fixed: URLSession) {
        self.init(make: { fixed })
    }

    public var current: URLSession { lock.withLock { session } }

    /// A new session in place of the current one. `cause` goes in a debug line, never a host or a secret.
    public func renew(because cause: String = "a request") {
        renew(replacing: nil, because: cause)
    }

    /// A new session in place of `old` when `old` is still the current one, so many calls blocked on one session
    /// renew it once.
    public func renew(replacing old: URLSession?, because cause: String = "a request") {
        let gone: URLSession? = lock.withLock {
            if let old, old !== session { return nil }
            let next = make()
            guard next !== session else { return nil }
            defer { session = next }
            return session
        }
        guard let gone else { return }
        Log.debug("Server: a new connection after \(cause)")
        // A call that read the old session a moment ago still makes its task on it: invalidate it only later.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) { gone.finishTasksAndInvalidate() }
    }
}
