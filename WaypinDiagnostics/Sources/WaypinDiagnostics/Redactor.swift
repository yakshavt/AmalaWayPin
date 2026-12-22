import Foundation

/// Removes secrets from text before it leaves the phone: API keys, bearer tokens, passwords, JWTs,
/// e-mail addresses and long key-like strings. A log line is redacted when it is bundled, not when it
/// is written, so the in-memory buffer keeps the original for the developer's own debugging.
public enum Redactor {
    private static let rules: [(NSRegularExpression, String)] = {
        func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
        return [
            // Authorization: Bearer xxx / Authorization: xxx
            (rx(#"(authorization["']?\s*[:=]\s*["']?)(?:bearer\s+|basic\s+)?[^\s"',;]+"#), "$1[redacted]"),
            // x-api-key: xxx, api_key=xxx, "token": "xxx", password=xxx ...
            (rx(#"((?:x-api-key|api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|id[_-]?token|token|secret|password|passwd|signature)["']?\s*[:=]\s*["']?)[^\s"',;&}]+"#), "$1[redacted]"),
            // Waypin access / secret keys (wpk_..., wps_..., wpr_...)
            (rx(#"\bwp[krs]_[A-Za-z0-9_-]{6,}"#), "[redacted-key]"),
            // JWT
            (rx(#"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*"#), "[redacted-jwt]"),
            // e-mail
            (rx(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#), "[redacted-email]"),
            // long key-like blobs (base64 / hex), 40+ characters
            (rx(#"(?<![A-Za-z0-9+/_-])[A-Za-z0-9+/_-]{40,}={0,2}(?![A-Za-z0-9+/_-])"#), "[redacted-secret]"),
        ]
    }()

    public static func redact(_ text: String) -> String {
        var out = text
        for (rx, template) in rules {
            out = rx.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        return out
    }
}
