import XCTest
@testable import WaypinDiagnostics

final class DiagnosticsTests: XCTestCase {
    // MARK: redaction

    func testRedactsKeysTokensAndEmails() {
        let cases: [(String, [String])] = [
            ("X-API-Key: abcd1234secretvalue", ["abcd1234secretvalue"]),
            ("Authorization: Bearer abc.def.ghi", ["abc.def.ghi"]),
            ("GET /x?api_key=SUPERSECRET123&b=1", ["SUPERSECRET123"]),
            (#"{"token": "tok_live_9f8e7d6c", "ok": true}"#, ["tok_live_9f8e7d6c"]),
            ("password=hunter2 user ok", ["hunter2"]),
            ("jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.SflKxwRJSMeKKF2QT4fwpM done", ["eyJhbGciOiJIUzI1NiJ9"]),
            ("mail me at tester.one@example.co.in please", ["tester.one@example.co.in"]),
            ("key wpk_AbCdEf123456 and wps_ZyXwVu987654 here", ["wpk_AbCdEf123456", "wps_ZyXwVu987654"]),
            ("blob QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5YWJjZGVm end", ["QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5YWJjZGVm"]),
        ]
        for (input, secrets) in cases {
            let out = Redactor.redact(input)
            for s in secrets { XCTAssertFalse(out.contains(s), "still has \(s): \(out)") }
            XCTAssertTrue(out.contains("[redacted"), out)
        }
    }

    func testOrdinaryTextIsKept() {
        let line = "localize ok map=amala-cloud0-aliked-v4d inliers=359 ms=2508 request 88D50C94-4B5D-43C9-BA0B-FE0C11DDEE60"
        XCTAssertEqual(Redactor.redact(line), line)
    }

    // MARK: ring buffer and summaries

    func testRingBufferKeepsTheNewestLines() {
        let log = DiagLog(capacity: 5)
        for i in 0..<12 { log.log(.info, "t", "line \(i)") }
        let s = log.snapshot()
        XCTAssertEqual(s.lines.map(\.text), ["line 7", "line 8", "line 9", "line 10", "line 11"])
    }

    func testOnlyTheLast20LocalizesAreKept() {
        let log = DiagLog()
        for i in 0..<27 { log.noteLocalize(LocalizeSummary(map: "m", status: 200, ok: true, inliers: i, latencyMs: 100 + i)) }
        let s = log.snapshot().localizes
        XCTAssertEqual(s.count, 20)
        XCTAssertEqual(s.first?.inliers, 7)
        XCTAssertEqual(s.last?.inliers, 26)
    }

    // MARK: zip

    func testZipIsReadableByUnzip() throws {
        let zip = ZipWriter.build(files: [("a.txt", Data("hello".utf8)), ("dir/b.json", Data("{\"x\":1}".utf8))])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zip-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("t.zip")
        try zip.write(to: file)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-q", "-o", file.path, "-d", dir.appendingPathComponent("out").path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("out/a.txt")), "hello")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("out/dir/b.json")), "{\"x\":1}")
    }

    func testCRC32OfKnownText() {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF43926)
    }

    // MARK: bundle

    private func unzipped(_ zip: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bundle-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("b.zip")
        try zip.write(to: file)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-q", "-o", file.path, "-d", dir.appendingPathComponent("out").path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return dir.appendingPathComponent("out")
    }

    private func sampleLog() -> DiagLog {
        let log = DiagLog()
        log.configure(app: "Amala Navigation", appId: "com.example.app", version: "0.1.0", build: "14", extra: ["model": "iPhone14,5", "lidar": "false"])
        log.setTracking("limited: excessiveMotion")
        log.log(.info, "client", #"ios-step {"language":"english","step":"locating"}"#)
        log.log(.warning, "client", #"ios-localize {"error":"Could not localize","ms":2490,"ok":false,"status":404}"#)
        log.log(.info, "net", "GET /api-test/v1/venues/amala-ims/buildings X-API-Key: 7f3a9c1d2b4e5f60718293a4b5c6d7e8 -> 200")
        log.log(.error, "support", "tester sent from tester.one@example.com, Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.abcDEF123456 wpk_AbCdEf123456")
        log.noteLocalize(LocalizeSummary(requestId: "8BEF229B-ECFC-481C-89F5-CDB322F98575", map: nil, status: 404, ok: false, inliers: nil, latencyMs: 2490, error: "Could not localize"))
        log.noteLocalize(LocalizeSummary(requestId: "A1", map: "amala-cloud0-aliked-v4d", status: 200, ok: true, inliers: 417, latencyMs: 2512))
        return log
    }

    func testBundleFollowsTheContractWithSecretsRemoved() throws {
        let b = DiagBundle.make(log: sampleLog(), server: "https://meeneko.yaksha.io/api-test", notes: "mail tester@example.com")
        XCTAssertTrue(b.filename.hasPrefix("waypin-diagnostics-amala-navigation-"))
        let out = try unzipped(b.zip)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: out.path))
        XCTAssertEqual(names, ["waypin-diagnostics.json", "app-log-tail.txt"])
        let jsonData = try Data(contentsOf: out.appendingPathComponent("waypin-diagnostics.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, "waypin-diagnostics")
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertEqual(json["platform"] as? String, "ios-native")
        XCTAssertEqual((json["ar"] as? [String: Any])?["tracking_state"] as? String, "limited: excessiveMotion")
        XCTAssertEqual((json["logs"] as? [[String: Any]])?.count, 4)
        XCTAssertEqual((json["requests"] as? [[String: Any]])?.count, 2)
        let all = String(decoding: jsonData, as: UTF8.self) + (try String(contentsOf: out.appendingPathComponent("app-log-tail.txt")))
        for secret in ["7f3a9c1d2b4e5f60718293a4b5c6d7e8", "tester.one@example.com", "tester@example.com", "wpk_AbCdEf123456", "eyJhbGciOiJIUzI1NiJ9"] {
            XCTAssertFalse(all.contains(secret), secret)
        }
        XCTAssertEqual(b.badRequestIds, ["8BEF229B-ECFC-481C-89F5-CDB322F98575"])
        XCTAssertEqual(b.mapId, "amala-cloud0-aliked-v4d")
        XCTAssertTrue(b.summary.contains("Log lines: 4"))
    }

    /// Writes a sample bundle when DIAG_SAMPLE_OUT names a folder (for the report; skipped otherwise).
    func testWriteSampleBundle() throws {
        guard let out = ProcessInfo.processInfo.environment["DIAG_SAMPLE_OUT"] else { return }
        let b = DiagBundle.make(log: sampleLog(), server: "https://meeneko.yaksha.io/api-test")
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try b.zip.write(to: URL(fileURLWithPath: out).appendingPathComponent(b.filename))
    }

    /// Files one real ticket when WAYPIN_API_BASE / WAYPIN_ACCESS_KEY / WAYPIN_SECRET_KEY are set (skipped otherwise).
    func testFileSampleTicketOnTestApi() async throws {
        let e = ProcessInfo.processInfo.environment
        guard let base = e["WAYPIN_API_BASE"], let a = e["WAYPIN_ACCESS_KEY"], let k = e["WAYPIN_SECRET_KEY"], let url = URL(string: base) else { return }
        let b = DiagBundle.make(log: sampleLog(), server: base)
        let c = TicketClient(config: .init(baseURL: url, auth: .basic(access: a, secret: k)))
        let id = try await c.submit(TicketFields(title: "SAMPLE ios-native ticket", description: "SAMPLE from the iOS agent: format check, no real problem.", venue: "amala-ims"), bundle: b)
        try id.write(toFile: e["TICKET_ID_OUT"] ?? "/dev/null", atomically: true, encoding: .utf8)
    }

    /// Files one real ticket with a report key when WAYPIN_API_BASE and WAYPIN_REPORT_KEY are set (skipped otherwise).
    func testFileSampleTicketWithReportKey() async throws {
        let e = ProcessInfo.processInfo.environment
        guard let base = e["WAYPIN_API_BASE"], let key = e["WAYPIN_REPORT_KEY"], let url = URL(string: base) else { return }
        let c = TicketClient(config: .init(baseURL: url, auth: .reportKey(key)))
        let id = try await c.submit(TicketFields(title: "SAMPLE ios-native ticket (report key)", description: "SAMPLE from the iOS agent: report-key path, no real problem.", venue: e["WAYPIN_REPORT_VENUE"]), bundle: DiagBundle.make(log: sampleLog(), server: base))
        try id.write(toFile: e["TICKET_ID_OUT"] ?? "/dev/null", atomically: true, encoding: .utf8)
    }

    /// Live check with a deliberately wrong report key: the test API must answer 401 (set LIVE_TICKET_API to the base).
    func testWrongReportKeyIsRefusedByTestApi() async throws {
        guard let base = ProcessInfo.processInfo.environment["LIVE_TICKET_API"], let url = URL(string: base) else { return }
        let c = TicketClient(config: .init(baseURL: url, auth: .reportKey("wpr_00000000000000000000000000000000")))
        do { _ = try await c.submit(TicketFields(title: "SAMPLE wrong key", description: "401 check"), bundle: DiagBundle.make(log: sampleLog())); XCTFail("accepted") }
        catch { XCTAssertEqual(error as? TicketClient.Failure, .unauthorized) }
    }

    // MARK: ticket client

    final class Stub: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var status = 201
        nonisolated(unsafe) static var answer = #"{"id":"WP-0007"}"#
        nonisolated(unsafe) static var fail = false
        nonisolated(unsafe) static var body = Data()
        nonisolated(unsafe) static var path = ""
        nonisolated(unsafe) static var contentType = ""
        nonisolated(unsafe) static var authorization = ""
        nonisolated(unsafe) static var reportKey = ""
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            if Stub.fail { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
            Stub.path = request.url?.path ?? ""
            Stub.contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
            Stub.authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
            Stub.reportKey = request.value(forHTTPHeaderField: "X-Waypin-Report-Key") ?? ""
            var body = request.httpBody
            if body == nil, let s = request.httpBodyStream {
                s.open(); defer { s.close() }
                var d = Data(); var buf = [UInt8](repeating: 0, count: 8192)
                while s.hasBytesAvailable { let n = s.read(&buf, maxLength: 8192); if n <= 0 { break }; d.append(buf, count: n) }
                body = d
            }
            Stub.body = body ?? Data()
            let res = HTTPURLResponse(url: request.url!, statusCode: Stub.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Stub.answer.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func client(auth: TicketAuth? = .bearer("tok123")) -> TicketClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        return TicketClient(config: .init(baseURL: URL(string: "https://api.test")!, auth: auth), session: URLSession(configuration: cfg))
    }

    func testSubmitSendsMultipartWithTicketAndDiagnostics() async throws {
        Stub.fail = false; Stub.status = 201; Stub.answer = #"{"id":"WP-0007"}"#
        let bundle = DiagBundle.make(log: sampleLog())
        let id = try await client().submit(TicketFields(title: "Arrow wrong", description: "on stairs", venue: "amala-ims", contact: "a@b.co"), bundle: bundle)
        XCTAssertEqual(id, "WP-0007")
        XCTAssertEqual(Stub.path, "/v1/support/tickets")
        XCTAssertTrue(Stub.contentType.hasPrefix("multipart/form-data; boundary="))
        XCTAssertEqual(Stub.authorization, "Bearer tok123")
        let text = String(decoding: Stub.body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"ticket\""))
        XCTAssertTrue(text.contains("name=\"diagnostics\"; filename=\"waypin-diagnostics-"))
        XCTAssertTrue(text.contains("\"platform\":\"ios-native\""))
        XCTAssertTrue(text.contains("\"venue\":\"amala-ims\""))
        XCTAssertTrue(text.contains("\"request_ids\":[\"8BEF229B-ECFC-481C-89F5-CDB322F98575\"]"))
        XCTAssertTrue(text.contains("\"include_query_image\":false"))
    }

    func testBasicAuthHeader() async throws {
        Stub.fail = false; Stub.status = 201; Stub.answer = #"{"id":"WP-0001"}"#
        _ = try await client(auth: .basic(access: "a", secret: "b")).submit(TicketFields(title: "x", description: "y"), bundle: DiagBundle.make(log: DiagLog()))
        XCTAssertEqual(Stub.authorization, "Basic " + Data("a:b".utf8).base64EncodedString())
    }

    func testReportKeyHeaderAndLinkFragment() async throws {
        Stub.fail = false; Stub.status = 201; Stub.answer = #"{"id":"WP-0003"}"#
        _ = try await client(auth: .reportKey("wpr_abcdefghijklmnopqrstuvwxyz012345")).submit(TicketFields(title: "x", description: "y"), bundle: DiagBundle.make(log: DiagLog()))
        XCTAssertEqual(Stub.authorization, "ReportKey wpr_abcdefghijklmnopqrstuvwxyz012345")
        XCTAssertEqual(Stub.reportKey, "")
        XCTAssertEqual(Redactor.redact("k wpr_abcdefghijklmnopqrstuvwxyz012345"), "k [redacted-key]")
        XCTAssertTrue(TicketAuthStore.ingest(url: URL(string: "waypin-test://open#rk=wpr_abcdefghijklmnopqrstuvwxyz012345&tt=t467z114")!))
        XCTAssertEqual(TicketAuthStore.testerId, "t467z114")
        XCTAssertEqual(TicketAuthStore.load(), .reportKey("wpr_abcdefghijklmnopqrstuvwxyz012345"))
        TicketAuthStore.clear(); TicketAuthStore.testerId = nil
        XCTAssertFalse(TicketAuthStore.ingest(url: URL(string: "https://x.test/a#foo=1")!))
        XCTAssertFalse(TicketAuthStore.ingest(url: URL(string: "https://x.test/a#rk=notakey")!))
    }

    func testUnauthorizedAndRateLimitAreTold() async {
        Stub.fail = false
        for (code, want) in [(401, TicketClient.Failure.unauthorized), (429, .rateLimited)] {
            Stub.status = code; Stub.answer = #"{"detail":"no"}"#
            do { _ = try await client().submit(TicketFields(title: "x", description: "y"), bundle: DiagBundle.make(log: DiagLog())); XCTFail() }
            catch { XCTAssertEqual(error as? TicketClient.Failure, want) }
        }
    }

    func testNoSignInMeansNoRequest() async {
        do { _ = try await client(auth: nil).submit(TicketFields(title: "x", description: "y"), bundle: DiagBundle.make(log: DiagLog())); XCTFail() }
        catch { XCTAssertEqual(error as? TicketClient.Failure, .needsSignIn) }
    }

    func testOfflineIsReportedAsOffline() async {
        Stub.fail = true
        do { _ = try await client().submit(TicketFields(title: "x", description: "y"), bundle: DiagBundle.make(log: DiagLog())); XCTFail() }
        catch { XCTAssertEqual(error as? TicketClient.Failure, .offline) }
        Stub.fail = false
    }

    func testServerErrorCarriesTheStatus() async {
        Stub.fail = false; Stub.status = 422; Stub.answer = #"{"detail":"title required"}"#
        do { _ = try await client().submit(TicketFields(title: "", description: ""), bundle: DiagBundle.make(log: DiagLog())); XCTFail() }
        catch { XCTAssertEqual(error as? TicketClient.Failure, .server(422, "title required")) }
    }
}
