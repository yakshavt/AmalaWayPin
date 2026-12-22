import Foundation

/// POST /v1/auth/token with the app's bundle id, so a key that lists App IDs only works in the right app.
/// `app_id` and `platform` go in the JSON body, never in headers (the CDN drops X-Waypin-*).
/// The app id is client-declared: it stops accidental key reuse, it is not a proof (App Attest comes later).
public struct AuthTokenClient: Sendable {
    public struct Token: Equatable, Sendable {
        public var token: String
        public var appId: String?
        public var platform: String?
    }

    public enum Failure: LocalizedError, Equatable, Sendable {
        /// 403 `app_not_allowed`: the key lists App IDs and this app is not one. `detail` is the server's text.
        case appNotAllowed(detail: String)
        case http(Int)
        case offline
        case badAnswer

        public var errorDescription: String? {
            switch self {
            case .appNotAllowed(let d): return d.isEmpty ? "This app is not allowed for this key." : d
            case .http(let c): return "The sign-in server answered \(c)."
            case .offline: return "No connection."
            case .badAnswer: return "The sign-in server sent an answer the app does not understand."
            }
        }
    }

    public var base: URL
    public var appId: String
    let session: URLSession

    public init(base: URL, appId: String = Bundle.main.bundleIdentifier ?? "", session: URLSession = .shared) {
        self.base = base; self.appId = appId; self.session = session
    }

    func request(access: String, secret: String) throws -> URLRequest {
        var req = URLRequest(url: base.appendingPathComponent("v1/auth/token"), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Basic " + Data("\(access):\(secret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["app_id": appId, "platform": "ios"], options: [.sortedKeys])
        return req
    }

    public func token(access: String, secret: String) async throws -> Token {
        let req = try request(access: access, secret: secret)
        let data: Data, res: URLResponse
        do { (data, res) = try await session.data(for: req) } catch { throw Failure.offline }
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            if status == 403, o?["code"] as? String == "app_not_allowed" {
                throw Failure.appNotAllowed(detail: o?["detail"] as? String ?? "")
            }
            throw Failure.http(status)
        }
        guard let t = (o?["access_token"] ?? o?["token"]) as? String else { throw Failure.badAnswer }
        return Token(token: t, appId: o?["app_id"] as? String, platform: o?["platform"] as? String)
    }
}
