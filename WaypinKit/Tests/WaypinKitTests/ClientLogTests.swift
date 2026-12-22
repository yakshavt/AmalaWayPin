import XCTest
@testable import WaypinKit

final class ClientLogTests: XCTestCase {
    func testReportShapeMatchesTheWebApp() throws {
        let log = ClientLog()
        log.configure(build: "ios 0.1.0 (2)", device: ["model": "iPhone14,5", "os": "iOS 26.2.1"])
        let d = try XCTUnwrap(log.body(event: "ios-localize", data: ["ok": true, "inliers": 744]))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
        XCTAssertEqual(o["event"] as? String, "ios-localize")
        XCTAssertEqual(o["build"] as? String, "ios 0.1.0 (2)")
        XCTAssertEqual(o["session"] as? String, log.session)
        XCTAssertEqual(log.session.count, 8)
        XCTAssertEqual((o["device"] as? [String: Any])?["model"] as? String, "iPhone14,5")
        XCTAssertEqual((o["data"] as? [String: Any])?["inliers"] as? Int, 744)
    }

    func testOversizeReportIsCutDown() throws {
        let log = ClientLog()
        let d = try XCTUnwrap(log.body(event: "ios-big", data: ["x": String(repeating: "a", count: 9000)]))
        XCTAssertLessThanOrEqual(d.count, 8000)
        XCTAssertTrue(String(decoding: d, as: UTF8.self).contains("truncated"))
    }

    /// The server answers 429 to a keyless phone that is too fast: the same report is sent again, then the next.
    func testRetriesAfter429ThenSendsTheRest() async throws {
        final class Stub: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var statuses: [Int] = [429, 200, 200]
            nonisolated(unsafe) static var events: [String] = []
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                if let b = request.httpBody ?? request.httpBodyStream.flatMap({ s -> Data in
                    s.open(); defer { s.close() }
                    var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
                    while s.hasBytesAvailable { let n = s.read(&buf, maxLength: 4096); if n <= 0 { break }; data.append(buf, count: n) }
                    return data
                }), let o = try? JSONSerialization.jsonObject(with: b) as? [String: Any] {
                    Stub.events.append(o["event"] as? String ?? "?")
                }
                let status = Stub.statuses.isEmpty ? 200 : Stub.statuses.removeFirst()
                let res = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("{}".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        let log = ClientLog()
        log.configure(build: "t", device: [:], host: URL(string: "https://stub.test")!, session: URLSession(configuration: cfg))
        log.send("one"); log.send("two")
        try await Task.sleep(nanoseconds: 3_500_000_000)
        XCTAssertEqual(Stub.events, ["one", "one", "two"])
    }
}
