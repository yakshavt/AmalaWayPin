import Foundation
import Security

/// How the ticket API is told who is asking (docs/plans/support-tickets.md §1: no anonymous tickets).
public enum TicketAuth: Equatable, Sendable {
    /// A Waypin token (POST /v1/auth/token), or a console token of an invited tester.
    case bearer(String)
    /// An access key and its secret (HTTP Basic), as for /v1/auth/token.
    case basic(access: String, secret: String)
    /// The per-venue report key from the tester link (`#rk=wpr_...`): accepted on the ticket route only.
    case reportKey(String)

    /// Header name and value. The value is never logged or shown.
    var field: (name: String, value: String) {
        switch self {
        case .bearer(let t): return ("Authorization", "Bearer \(t)")
        case .basic(let a, let s): return ("Authorization", "Basic " + Data("\(a):\(s)".utf8).base64EncodedString())
        // The gateway drops X- headers, so the key travels in Authorization (contract 9ad65da).
        case .reportKey(let k): return ("Authorization", "ReportKey \(k)")
        }
    }
}

/// The tester's sign-in for tickets, kept in the Keychain on this phone only.
public enum TicketAuthStore {
    private static let service = "com.immersiveskillsacademy.waypin.tickets"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func write(_ account: String, _ value: String) {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    public static func load() -> TicketAuth? {
        if let t = read("token"), !t.isEmpty { return .bearer(t) }
        if let k = read("reportkey"), !k.isEmpty { return .reportKey(k) }
        if let a = read("access"), let s = read("secret"), !a.isEmpty, !s.isEmpty { return .basic(access: a, secret: s) }
        return nil
    }

    public static func save(_ auth: TicketAuth) {
        clear()
        switch auth {
        case .bearer(let t): write("token", t)
        case .basic(let a, let s): write("access", a); write("secret", s)
        case .reportKey(let k): write("reportkey", k)
        }
    }

    /// The tester id (`tt=`) of the last tester link: not a secret, it names who files the tickets.
    public static var testerId: String? {
        get { UserDefaults.standard.string(forKey: "waypin.tester") }
        set { UserDefaults.standard.set(newValue, forKey: "waypin.tester") }
    }

    private static func plain(_ v: String, max: Int) -> Bool {
        !v.isEmpty && v.count <= max && v.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    /// A tester link's fragment (`...#rk=wpr_<32 chars>&tt=<tester id>`): the key goes to the Keychain, the tester id
    /// to the defaults. Returns true if a report key was found.
    @discardableResult
    public static func ingest(url: URL) -> Bool {
        guard let frag = url.fragment else { return false }
        var found = false
        for part in frag.split(separator: "&") {
            if part.hasPrefix("rk=") {
                let k = String(part.dropFirst(3))
                if k.hasPrefix("wpr_"), k.count >= 12, plain(k, max: 80) { save(.reportKey(k)); found = true }
            } else if part.hasPrefix("tt=") {
                let t = String(part.dropFirst(3))
                if plain(t, max: 64) { testerId = t }
            }
        }
        return found
    }

    public static func clear() {
        for a in ["token", "access", "secret", "reportkey"] { SecItemDelete(query(a) as CFDictionary) }
    }
}

/// The form fields of a ticket (the `ticket` part of the upload).
public struct TicketFields: Sendable {
    public var title: String
    public var description: String
    public var venue: String?
    public var contact: String?
    /// The tester id from the tester link; added to the description (the contract has no tester field).
    public var tester: String?
    public init(title: String, description: String, venue: String? = nil, contact: String? = nil, tester: String? = nil) {
        self.title = title; self.description = description; self.venue = venue; self.contact = contact; self.tester = tester
    }
}

/// Sends a support ticket with the bundle: POST <base>/v1/support/tickets, multipart, parts `ticket` (JSON) and
/// `diagnostics` (the zip, at most 5 MB). Platform "ios-native".
public struct TicketClient: Sendable {
    public struct Config: Sendable {
        /// The API base, e.g. https://meeneko.yaksha.io/api-test (test) or .../api (live, only on the user's go).
        public var baseURL: URL
        public var auth: TicketAuth?
        public init(baseURL: URL, auth: TicketAuth? = nil) { self.baseURL = baseURL; self.auth = auth }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// No network (offline, timeout): the caller falls back to the share sheet.
        case offline
        /// No sign-in saved on this phone.
        case needsSignIn
        case tooBig
        /// 401: the key or token is wrong or revoked.
        case unauthorized
        /// 429: more than 10 tickets an hour from this sender and device.
        case rateLimited
        case server(Int, String)
        case badAnswer
    }

    public let config: Config
    let session: URLSession

    public init(config: Config, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    /// The `ticket` JSON of the upload.
    func ticketJSON(_ f: TicketFields, bundle: DiagBundle) throws -> Data {
        var o: [String: Any] = [
            "title": String(Redactor.redact(f.title).prefix(120)),
            "description": String((Redactor.redact(f.description) + (f.tester.map { "\n\nTester: \($0)" } ?? "")).prefix(5000)),
            "platform": DiagBundle.platform,
            "sdk_version": bundle.sdkVersion,
            "device": bundle.device,
            "include_query_image": false,
        ]
        if let v = f.venue { o["venue"] = v }
        if let m = bundle.mapId { o["map_id"] = m }
        if !bundle.badRequestIds.isEmpty { o["request_ids"] = Array(bundle.badRequestIds.suffix(20)) }
        if let c = f.contact, !c.isEmpty { o["contact"] = c }          // the one place an e-mail is kept
        return try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    func multipart(boundary: String, ticket: Data, bundle: DiagBundle) -> Data {
        var b = Data()
        func add(_ s: String) { b.append(Data(s.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"ticket\"\r\nContent-Type: application/json\r\n\r\n")
        b.append(ticket)
        add("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"diagnostics\"; filename=\"\(bundle.filename)\"\r\nContent-Type: application/zip\r\n\r\n")
        b.append(bundle.zip)
        add("\r\n--\(boundary)--\r\n")
        return b
    }

    /// Returns the ticket id (for example "WP-0007").
    public func submit(_ fields: TicketFields, bundle: DiagBundle) async throws -> String {
        guard let auth = config.auth else { throw Failure.needsSignIn }
        guard bundle.zip.count <= DiagBundle.maxBytes else { throw Failure.tooBig }
        let boundary = "waypin-\(UUID().uuidString)"
        var req = URLRequest(url: config.baseURL.appendingPathComponent("v1/support/tickets"), timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(auth.field.value, forHTTPHeaderField: auth.field.name)
        req.httpBody = multipart(boundary: boundary, ticket: try ticketJSON(fields, bundle: bundle), bundle: bundle)
        let data: Data, res: URLResponse
        do { (data, res) = try await session.data(for: req) } catch { throw Failure.offline }
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String ?? ""
            if status == 401 { throw Failure.unauthorized }
            if status == 429 { throw Failure.rateLimited }
            throw Failure.server(status, detail)
        }
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = o["id"] as? String
        else { throw Failure.badAnswer }
        return id
    }
}
