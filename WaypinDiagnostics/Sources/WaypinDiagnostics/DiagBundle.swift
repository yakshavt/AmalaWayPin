import Foundation

/// The support bundle, in the shape shared by Unity, web and the native apps (docs/plans/support-tickets.md §2):
/// a zip with `waypin-diagnostics.json` (format "waypin-diagnostics", version 1) and `app-log-tail.txt`.
/// Every text goes through `Redactor` (the server removes secrets again before it stores anything).
/// No camera image is ever included: the apps do not keep their query frames.
public struct DiagBundle: Sendable {
    public var zip: Data
    public var filename: String
    /// What the tester is shown before sending.
    public var summary: String
    /// The same object as `waypin-diagnostics.json`.
    public var diagnostics: [String: Any]
    /// The values the ticket form needs from the diagnostics.
    public var sdkVersion: String
    public var device: String
    public var mapId: String?
    /// Request ids of the failed localize requests among the last 20 (for the ticket's `request_ids`).
    public var badRequestIds: [String]

    public static let platform = "ios-native"
    public static let format = "waypin-diagnostics"
    /// The bundle keeps this many of the newest log lines (the contract allows 2000).
    public static let maxLines = 1000
    /// The upload limit of the ticket API.
    public static let maxBytes = 5 * 1024 * 1024

    /// `server`: the API base the app talks to, for the file's `server` field.
    public static func make(log: DiagLog = .shared, server: String? = nil, notes: String = "", date: Date = Date()) -> DiagBundle {
        let snap = log.snapshot()
        let lines = Array(snap.lines.suffix(maxLines))

        func level(_ l: DiagLog.Level) -> String { l == .warning ? "warn" : l.rawValue }
        let logs: [[String: Any]] = lines.map {
            ["t": $0.time, "level": level($0.level), "msg": String(Redactor.redact($0.text).prefix(2000)), "source": $0.category]
        }
        let requests: [[String: Any]] = snap.localizes.map { l in
            var r: [String: Any] = ["t": l.time, "status": l.status, "ms": l.latencyMs, "ok": l.ok]
            if let id = l.requestId { r["request_id"] = id }
            if let m = l.map { r["map_id"] = m }
            r["inliers"] = l.inliers.map { $0 as Any } ?? NSNull()
            r["error"] = l.error.map { Redactor.redact($0) as Any } ?? NSNull()
            return r
        }
        let maps = Array(Set(snap.localizes.compactMap(\.map))).sorted()
        let device = "\(snap.info.device), iOS \(snap.info.os)"
        var d: [String: Any] = [
            "format": format,
            "version": 1,
            "created_at": DiagLog.iso(date),
            "platform": platform,
            "sdk_version": snap.info.version,
            "os": "iOS \(snap.info.os)",
            "device": snap.info.device,
            "app": ["id": snap.info.appId, "version": snap.info.version, "build": snap.info.build],
            "ar": ["tracking_state": snap.info.tracking, "session_id": snap.info.session],
            "maps": maps,
            "settings": snap.info.extra.mapValues(Redactor.redact),
            "logs": logs,
            "requests": requests,
        ]
        if let server { d["server"] = server }
        if !notes.isEmpty { d["notes"] = Redactor.redact(notes) }

        let json = (try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        let tail = lines.suffix(300).map { "\($0.time) \($0.level.rawValue.uppercased()) [\($0.category)] \(Redactor.redact($0.text))" }
            .joined(separator: "\n")
        let stamp = DiagLog.iso(date).replacingOccurrences(of: ":", with: "").prefix(15)
        let app = snap.info.app.lowercased().replacingOccurrences(of: " ", with: "-")
        let summary = """
        App: \(snap.info.app) \(snap.info.version) (\(snap.info.build))
        Device: \(device)
        AR tracking: \(snap.info.tracking)
        Log lines: \(lines.count) (keys, tokens and e-mails removed)
        Localize requests: \(requests.count) (no images, no keys, no positions)
        """
        return DiagBundle(
            zip: ZipWriter.build(files: [("waypin-diagnostics.json", json), ("app-log-tail.txt", Data(tail.utf8))], date: date),
            filename: "waypin-diagnostics-\(app)-\(stamp)-\(snap.info.session).zip",
            summary: summary, diagnostics: d, sdkVersion: snap.info.version, device: device,
            mapId: maps.last,
            badRequestIds: snap.localizes.filter { !$0.ok }.compactMap(\.requestId))
    }

    /// Writes the zip to a temporary file for the share sheet.
    public func writeToTemporaryFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try zip.write(to: url, options: .atomic)
        return url
    }
}
