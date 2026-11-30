import XCTest
@testable import MossadCore

/// A network that blocks the owner's server on every call, not only the hello, and a connection that a block left.
final class ServerBlockTests: XCTestCase {
    private let connection = ServerConnection(address: URL(string: "https://notes.example.com")!, secret: "owner-secret")
    private let page = Data("<!DOCTYPE html><html><body>Blocked by policy</body></html>".utf8)

    override func tearDown() {
        StubURLProtocol.handler = nil
        StubURLProtocol.responseHeaders = nil
    }

    private func stubSessions(_ made: SessionCount) -> ServerSessions {
        ServerSessions(make: {
            made.add()
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubURLProtocol.self]
            return URLSession(configuration: config)
        })
    }

    func testRefusalRule() {
        typealias Row = (status: Int, type: String?, body: Data, final: String?, expected: ServerError)
        let host = "notes.example.com"
        let rows: [Row] = [
            // The answer a VPN's gateway gave: 403 with nothing in it.
            (403, nil, Data(), nil, .networkBlocked(host: host, sign: .empty)),
            (403, "text/plain", Data(" \n".utf8), nil, .networkBlocked(host: host, sign: .empty)),
            (403, "text/html", page, nil, .networkBlocked(host: host, sign: .page)),
            (403, nil, page, nil, .networkBlocked(host: host, sign: .page)),
            // The Worker's own refusal stays its own.
            (403, "application/json", Data(#"{"error": "forbidden"}"#.utf8), nil, .http(403, "forbidden")),
            (404, "application/json", Data(#"{"error": "Not found."}"#.utf8), nil, .http(404, "Not found.")),
            (401, nil, Data(), nil, .wrongSecret),
            (401, "text/html", page, nil, .wrongSecret),
            // Other codes are not "blocked", whatever their body.
            (503, nil, Data(), nil, .http(503, "")),
            (503, "text/html", page, nil, .http(503, "")),
            (451, "text/html", page, nil, .http(451, "")),
            (407, "text/html", page, nil, .http(407, "")),
            (500, nil, Data(), nil, .http(500, "")),
            // A storage host's XML is not a gateway.
            (403, "application/xml", Data(#"<?xml version="1.0"?><Error/>"#.utf8), nil, .http(403, "")),
            // A redirect to another host on a call to a server that worked.
            (403, "text/html", page, "gateway.example.net", .networkBlocked(host: host, sign: .redirect)),
        ]
        for (i, r) in rows.enumerated() {
            XCTAssertEqual(HelloAnswer.refusal(status: r.status, contentType: r.type, body: r.body, host: host, finalHost: r.final),
                           r.expected, "row \(i)")
        }
    }

    func testHelloReadsAnEmpty403AsBlocked() {
        XCTAssertEqual(HelloAnswer(status: 403, contentType: nil, body: Data(), error: nil, host: "notes.example.com", finalHost: nil), .blocked(.empty))
        XCTAssertEqual(HelloAnswer(status: 200, contentType: nil, body: Data(), error: nil, host: "notes.example.com", finalHost: nil), .notMossad)
        XCTAssertEqual(HelloAnswer(status: 503, contentType: nil, body: Data(), error: nil, host: "notes.example.com", finalHost: nil), .notMossad)
        // During setup an empty 403 from a new address is not a block: a wrong address can give it too.
        let e = HelloAnswer.setupError(ServerError.networkBlocked(host: "new.example.com", sign: .empty), typedHost: "new.example.com", connectedHost: nil)
        XCTAssertEqual(e as? ServerError, .notMossad)
    }

    func testEmptyAnswerWords() {
        for context in [FriendlyError.Context.syncing, .sharing] {
            let e = FriendlyError(ServerError.networkBlocked(host: "notes.example.com", sign: .empty), context: context, service: "your server")
            XCTAssertEqual(e.kind, .networkBlocked)
            XCTAssertEqual(e.title, "Your network blocks your server")
            XCTAssertTrue(e.canRetry)
        }
    }

    /// Every call, not only the hello: the PUT and the DELETE of a sync, and a share.
    func testEveryCallSaysBlocked() async {
        let blocked = ServerError.networkBlocked(host: "notes.example.com", sign: .empty)
        StubURLProtocol.handler = { _ in (403, Data()) }
        let client = ServerClient(connection, session: StubURLProtocol.session())
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail("blocked") } catch { XCTAssertEqual(error as? ServerError, blocked) }
        do { _ = try await client.shares(); XCTFail("blocked") } catch { XCTAssertEqual(error as? ServerError, blocked) }
        let store = ServerStore(connection, session: StubURLProtocol.session())
        do { _ = try await store.delete(["a"]); XCTFail("blocked") } catch { XCTAssertEqual(error as? ServerError, blocked) }
        // A save does not hide a block behind a log line: the pass stops and says so.
        do {
            _ = try await store.save([StoredRecord(name: "m1", type: "Meeting")])
            XCTFail("blocked")
        } catch {
            XCTAssertEqual(error as? ServerError, blocked)
        }
    }

    func testWorkerRefusalsStayAsTheyWere() async {
        let client = ServerClient(connection, session: StubURLProtocol.session())
        StubURLProtocol.handler = { _ in (403, Data(#"{"error": "forbidden"}"#.utf8)) }
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail() } catch { XCTAssertEqual(error as? ServerError, .http(403, "forbidden")) }
        StubURLProtocol.handler = { _ in (401, Data()) }
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail() } catch { XCTAssertEqual(error as? ServerError, .wrongSecret) }
        StubURLProtocol.handler = { _ in (503, Data()) }
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail() } catch { XCTAssertEqual(error as? ServerError, .http(503, "")) }
    }

    /// After a block, the next call goes on a new session, so a Retry after the network changed needs no restart.
    func testABlockRenewsTheSession() async throws {
        let made = SessionCount()
        let sessions = stubSessions(made)
        XCTAssertEqual(made.value, 1)
        let first = sessions.current
        let client = ServerClient(connection, sessions: sessions)
        StubURLProtocol.handler = { _ in (403, Data()) }
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail("blocked") } catch {}
        XCTAssertEqual(made.value, 2)
        XCTAssertFalse(sessions.current === first, "the blocked session is not used again")
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok": true}"#.utf8)) }
        try await client.putConfig(owner: "Avery Webb")
        XCTAssertEqual(made.value, 2, "a success keeps the session")
        // Another refusal keeps it too.
        StubURLProtocol.handler = { _ in (503, Data()) }
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail() } catch {}
        XCTAssertEqual(made.value, 2)
    }

    /// Two calls blocked on one session renew it once: the second does not throw away the new one.
    func testRenewOnlyReplacesTheSessionThatWasBlocked() {
        let made = SessionCount()
        let sessions = ServerSessions(make: { made.add(); return URLSession(configuration: .ephemeral) })
        let old = sessions.current
        sessions.renew(replacing: old)
        let fresh = sessions.current
        sessions.renew(replacing: old)
        XCTAssertTrue(sessions.current === fresh)
        XCTAssertEqual(made.value, 2)
        sessions.renew()
        XCTAssertFalse(sessions.current === fresh)
        XCTAssertEqual(made.value, 3)
    }

    /// A hello that is blocked renews too (the sync's first call).
    func testABlockedHelloRenews() async {
        let made = SessionCount()
        let sessions = stubSessions(made)
        StubURLProtocol.handler = { _ in (403, Data()) }
        do { _ = try await ServerClient(connection, sessions: sessions).hello(); XCTFail() } catch {
            XCTAssertEqual(error as? ServerError, .networkBlocked(host: "notes.example.com", sign: .empty))
        }
        XCTAssertEqual(made.value, 2)
    }

    /// A redirect to another host is a block whatever its status: a 200 from a gateway's page is never a record sent
    /// or an asset received.
    func testARedirectToAnotherHostIsABlockAtAnyStatus() async {
        let redirect = ServerError.networkBlocked(host: "notes.example.com", sign: .redirect)
        StubURLProtocol.handler = { _ in (200, Data(#"{"ok": true}"#.utf8)) }
        let made = SessionCount()
        let sessions = stubSessions(made)
        StubURLProtocol.responseURL = { _ in URL(string: "https://portal.example.net/login") }
        let client = ServerClient(connection, sessions: sessions)
        do { try await client.putConfig(owner: "Avery Webb"); XCTFail("blocked") } catch { XCTAssertEqual(error as? ServerError, redirect) }
        XCTAssertEqual(made.value, 2, "the block renews the session")
        let store = ServerStore(connection, sessions: sessions)
        do {
            let saved = try await store.save([StoredRecord(name: "m1", type: "Meeting")])
            XCTFail("blocked, but saved \(saved)")
        } catch {
            XCTAssertEqual(error as? ServerError, redirect)
        }
        // Its www form is the same server.
        StubURLProtocol.responseURL = { r in URL(string: "https://www.notes.example.com" + r.url.path) }
        do { try await client.putConfig(owner: "Avery Webb") } catch { XCTFail("the same server: \(error)") }
        StubURLProtocol.responseURL = nil
    }

    /// The backup's HEAD and DELETE: a gateway's 403 is no answer, and it renews the session.
    func testTheBackupsChecksRenewOnABlock() async {
        let made = SessionCount()
        let sessions = stubSessions(made)
        let archive = ServerArchive(connection, id: "srv-1", maxBytes: nil, sessions: sessions)
        let key = archive.key(for: "c1")
        StubURLProtocol.handler = { _ in (403, Data()) }
        let presence = await archive.presence(key)
        XCTAssertEqual(presence, .unknown)
        XCTAssertEqual(made.value, 2)
        let removed = await archive.remove(key)
        XCTAssertFalse(removed)
        XCTAssertEqual(made.value, 3)
        // A 404 is still a known absence, and a removal of nothing is done; neither renews.
        StubURLProtocol.handler = { _ in (404, Data()) }
        let absent = await archive.presence(key)
        XCTAssertEqual(absent, .absent)
        let gone = await archive.remove(key)
        XCTAssertTrue(gone)
        XCTAssertEqual(made.value, 3)
    }

    /// A change of the network's interfaces (a VPN turned on or off) is a reason to start again; the first reading
    /// and a reading with the same interfaces are not.
    func testPathChangeRule() {
        let wifi = NetworkPath.Shape(satisfied: true, interfaces: ["en0"])
        let vpn = NetworkPath.Shape(satisfied: true, interfaces: ["en0", "utun4"])
        XCTAssertFalse(NetworkPath.Shape.renews(from: nil, to: wifi))
        XCTAssertFalse(NetworkPath.Shape.renews(from: wifi, to: wifi))
        XCTAssertTrue(NetworkPath.Shape.renews(from: vpn, to: wifi))
        XCTAssertTrue(NetworkPath.Shape.renews(from: wifi, to: vpn))
        XCTAssertTrue(NetworkPath.Shape.renews(from: NetworkPath.Shape(satisfied: false, interfaces: []), to: wifi))
    }
}

private final class SessionCount: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}
