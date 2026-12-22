import Foundation
import os

/// One localize request, as the support bundle reports it: no image, no key, no position.
public struct LocalizeSummary: Codable, Equatable, Sendable {
    public var time: String
    public var requestId: String?
    public var map: String?
    public var status: Int
    public var ok: Bool
    public var inliers: Int?
    public var latencyMs: Int
    public var error: String?

    public init(time: Date = Date(), requestId: String? = nil, map: String? = nil, status: Int, ok: Bool, inliers: Int? = nil,
                latencyMs: Int, error: String? = nil) {
        self.time = DiagLog.iso(time)
        self.requestId = requestId
        self.map = map; self.status = status; self.ok = ok; self.inliers = inliers; self.latencyMs = latencyMs; self.error = error
    }
}

/// App and device facts for the bundle.
public struct DiagInfo: Codable, Equatable, Sendable {
    public var app = "unknown"
    /// The bundle identifier, for `app.id` in the diagnostics file.
    public var appId = ""
    public var version = "?"
    public var build = "?"
    public var os = DiagInfo.osString()
    public var device = DiagInfo.deviceModel()
    public var tracking = "unknown"
    /// One id per app launch, to match a ticket with the server's lines of the same session.
    public var session = ""
    public var extra: [String: String] = [:]

    static func osString() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static func deviceModel() -> String {
        var sys = utsname()
        uname(&sys)
        return withUnsafePointer(to: &sys.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
    }
}

/// The app's diagnostic memory: a ring buffer of log lines (warnings and errors included), the last
/// localize summaries, and the app/device facts. Writes to the system log (OSLog) as well, so Console.app
/// and `log stream` still see everything. Thread safe; never throws.
public final class DiagLog: @unchecked Sendable {
    public static let shared = DiagLog()

    public enum Level: String, Codable, Sendable, CaseIterable { case debug, info, warning, error }

    public struct Line: Codable, Equatable, Sendable {
        public var time: String
        public var level: Level
        public var category: String
        public var text: String
    }

    public static let maxLocalizes = 20

    private let lock = NSLock()
    private var lines: [Line] = []
    private var localizes: [LocalizeSummary] = []
    private var info = DiagInfo()
    private let capacity: Int
    private let logger = Logger(subsystem: "com.immersiveskillsacademy.waypin", category: "diag")

    public init(capacity: Int = 2000) {
        self.capacity = capacity
        info.session = String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    /// Name and version of the app; call once at launch.
    public func configure(app: String, appId: String = Bundle.main.bundleIdentifier ?? "", version: String, build: String,
                          extra: [String: String] = [:]) {
        lock.lock(); defer { lock.unlock() }
        info.app = app; info.appId = appId; info.version = version; info.build = build; info.extra = extra
    }

    /// The ARKit tracking state ("normal", "limited: excessiveMotion", "notAvailable"), kept as the latest.
    public func setTracking(_ state: String) {
        lock.lock(); defer { lock.unlock() }
        info.tracking = state
    }

    public func log(_ level: Level, _ category: String, _ text: String) {
        let line = Line(time: Self.iso(Date()), level: level, category: category, text: text)
        lock.lock()
        lines.append(line)
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
        lock.unlock()
        switch level {
        case .debug: logger.debug("[\(category, privacy: .public)] \(text, privacy: .private)")
        case .info: logger.info("[\(category, privacy: .public)] \(text, privacy: .private)")
        case .warning: logger.warning("[\(category, privacy: .public)] \(text, privacy: .private)")
        case .error: logger.error("[\(category, privacy: .public)] \(text, privacy: .private)")
        }
    }

    public func noteLocalize(_ s: LocalizeSummary) {
        lock.lock(); defer { lock.unlock() }
        localizes.append(s)
        if localizes.count > Self.maxLocalizes { localizes.removeFirst(localizes.count - Self.maxLocalizes) }
    }

    public struct Snapshot: Sendable {
        public var info: DiagInfo
        public var lines: [Line]
        public var localizes: [LocalizeSummary]
    }

    public func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(info: info, lines: lines, localizes: localizes)
    }

    /// Forget everything (tests, or "clear logs").
    public func clear() {
        lock.lock(); defer { lock.unlock() }
        lines = []; localizes = []
    }
}
