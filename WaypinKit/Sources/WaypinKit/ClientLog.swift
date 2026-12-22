import Foundation

/// Diagnostics for the people who test the app: what the phone did, posted to the gateway's
/// POST /client-log (the same server file the web app's reports go to, `client.log`), so a test
/// can be read on the server without connecting the phone. No images, no GPS, no names: device
/// model, build, screens, localizer answers (map, inliers, time, map position), route requests,
/// fix verdicts, voice results and errors. Same shape as webxr/src/clientLog.ts:
/// `{session, event, build, device, data}`; events are named `ios-...`.
public final class ClientLog: @unchecked Sendable {
    public static let shared = ClientLog()

    /// One id per app launch, so the lines of one walk can be grouped.
    public let session: String = String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })

    private let queue = DispatchQueue(label: "waypin.clientlog")
    private var host = WaypinConfig.voiceHost
    private var session_: URLSession = .shared
    private var build = "ios"
    private var device: [String: Any] = [:]
    private var pending: [Data] = []
    private var draining = false
    private var enabled = true

    /// Keyless reports are rate-limited by the server (about one a second, a burst of 20): older ones
    /// wait in line and only this many are kept.
    static let maxPending = 60
    static let retryDelay: UInt64 = 1_100_000_000

    /// Called with every event before it is queued: the app copies it into its own diagnostic log
    /// (WaypinDiagnostics) for the support bundle. Set once at launch.
    public var mirror: (@Sendable (String, [String: Any]) -> Void)?

    public init() {}

    public func configure(build: String, device: [String: Any], host: URL? = nil, enabled: Bool = true, session: URLSession = .shared) {
        queue.sync {
            self.build = build
            self.device = device
            if let host { self.host = host }
            self.enabled = enabled
            self.session_ = session
        }
    }

    /// Report body (at most 8000 bytes: the server refuses more than 8 KB).
    func body(event: String, data: [String: Any]) -> Data? {
        let report: [String: Any] = ["session": session, "event": event, "build": build, "device": device,
                                     "data": data, "t": Date().timeIntervalSince1970]
        // A value JSON cannot hold (an Optional, say) would raise an exception: drop the report instead.
        guard JSONSerialization.isValidJSONObject(report),
              var d = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) else { return nil }
        if d.count > 8000 {
            let slim: [String: Any] = ["session": session, "event": event, "build": build, "data": ["truncated": true]]
            d = (try? JSONSerialization.data(withJSONObject: slim)) ?? d.prefix(8000)
        }
        return d
    }

    /// Fire and forget; never throws and never slows the app.
    public func send(_ event: String, _ data: [String: Any] = [:]) {
        mirror?(event, data)
        queue.async { [self] in
            guard enabled, let b = body(event: event, data: data) else { return }
            pending.append(b)
            if pending.count > Self.maxPending { pending.removeFirst(pending.count - Self.maxPending) }
            guard !draining else { return }
            draining = true
            Task { await self.drain() }
        }
    }

    private func next() -> (Data, URL, URLSession)? {
        queue.sync {
            guard let first = pending.first else { draining = false; return nil }
            return (first, host, session_)
        }
    }

    private func drain() async {
        while let (body, host, session) = next() {
            var req = URLRequest(url: host.appendingPathComponent("client-log"), timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            let status = (try? await session.data(for: req))
                .flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            if status == 429 { try? await Task.sleep(nanoseconds: Self.retryDelay); continue }   // same report again
            queue.sync { if !pending.isEmpty { pending.removeFirst() } }                          // sent, or lost: next
            try? await Task.sleep(nanoseconds: 300_000_000)                                       // stay under the rate
        }
    }
}
