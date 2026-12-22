import XCTest
@testable import WaypinKit

final class AuthTokenTests: XCTestCase {
    final class Stub: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var status = 200
        nonisolated(unsafe) static var answer = ""
        nonisolated(unsafe) static var body = Data()
        nonisolated(unsafe) static var headers: [String: String] = [:]
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Stub.headers = request.allHTTPHeaderFields ?? [:]
            var body = request.httpBody
            if body == nil, let s = request.httpBodyStream {
                s.open(); defer { s.close() }
                var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
                while s.hasBytesAvailable { let n = s.read(&buf, maxLength: 4096); if n <= 0 { break }; d.append(buf, count: n) }
                body = d
            }
            Stub.body = body ?? Data()
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Stub.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Stub.answer.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func client() -> AuthTokenClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        return AuthTokenClient(base: URL(string: "https://api.test")!, appId: "com.example.App", session: URLSession(configuration: cfg))
    }

    func testBodyCarriesAppIdAndPlatformNotHeaders() async throws {
        Stub.status = 200; Stub.answer = #"{"access_token":"tok","app_id":"com.example.App","platform":"ios"}"#
        let t = try await client().token(access: "a", secret: "b")
        XCTAssertEqual(t, .init(token: "tok", appId: "com.example.App", platform: "ios"))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Stub.body) as? [String: String])
        XCTAssertEqual(o, ["app_id": "com.example.App", "platform": "ios"])
        XCTAssertNil(Stub.headers.keys.first { $0.lowercased().hasPrefix("x-waypin") })
        XCTAssertEqual(Stub.headers["Authorization"], "Basic " + Data("a:b".utf8).base64EncodedString())
    }

    func testAppNotAllowedShowsTheServerText() async {
        Stub.status = 403
        Stub.answer = #"{"detail":"app id 'com.example.App' (ios) is not allowed for this key","code":"app_not_allowed"}"#
        do { _ = try await client().token(access: "a", secret: "b"); XCTFail() }
        catch {
            XCTAssertEqual(error as? AuthTokenClient.Failure, .appNotAllowed(detail: "app id 'com.example.App' (ios) is not allowed for this key"))
            XCTAssertEqual(error.localizedDescription, "app id 'com.example.App' (ios) is not allowed for this key")
        }
    }

    func testOtherErrorsKeepTheStatus() async {
        Stub.status = 401; Stub.answer = "{}"
        do { _ = try await client().token(access: "a", secret: "b"); XCTFail() }
        catch { XCTAssertEqual(error as? AuthTokenClient.Failure, .http(401)) }
    }
}
