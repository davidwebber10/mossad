import Foundation

/// Routes URLSession requests to a test handler.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Recorded {
        var method: String
        var url: URL
        var headers: [String: String]
        var body: Data
    }

    nonisolated(unsafe) static var handler: ((Recorded) -> (Int, Data))?
    nonisolated(unsafe) static var requests: [Recorded] = []
    /// Extra response headers for a request, for answers that carry their facts in headers (a HEAD).
    nonisolated(unsafe) static var responseHeaders: ((Recorded) -> [String: String])?
    /// Where the answer came from, when not the request's own address (a redirect that a gateway made).
    nonisolated(unsafe) static var responseURL: ((Recorded) -> URL?)?
    /// An answer whose connection breaks after its data arrived: the load ends with this error.
    nonisolated(unsafe) static var failure: ((Recorded) -> (any Error)?)?
    /// An answer whose connection stays open after its data arrived, as a stream that is not over: the load ends
    /// only when its task is cancelled.
    nonisolated(unsafe) static var staysOpen = false

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        requests = []
        responseHeaders = nil
        responseURL = nil
        failure = nil
        staysOpen = false
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        let recorded = Recorded(method: request.httpMethod ?? "GET", url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: body)
        Self.requests.append(recorded)
        let (status, data) = Self.handler?(recorded) ?? (404, Data())
        let response = HTTPURLResponse(url: Self.responseURL?(recorded) ?? request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"].merging(Self.responseHeaders?(recorded) ?? [:]) { $1 })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        if Self.staysOpen { return }
        if let error = Self.failure?(recorded) {
            // A moment later, as a connection breaks: the data that arrived is read first.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in client?.urlProtocol(self, didFailWithError: error) }
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
