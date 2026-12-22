import UIKit
import ARKit
import WaypinKit
import WaypinDiagnostics

/// Sets up the test diagnostics (WaypinKit.ClientLog): device, build, and what ARKit can do on this phone.
enum Diagnostics {
    static func start() {
        var sys = utsname()
        uname(&sys)
        let model = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let screen = UIScreen.main.nativeBounds
        ClientLog.shared.configure(
            build: "ios \(version) (\(build))",
            device: [
                "model": model,
                "os": "iOS \(UIDevice.current.systemVersion)",
                "screen": "\(Int(screen.width))x\(Int(screen.height))",
                "lidar": ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh),
                "people": ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth),
            ])
        DiagLog.shared.configure(app: "Amala Navigation", version: version, build: build,
                                 extra: ["model": model, "lidar": "\(ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh))"])
        // every client-log event is also a line of the support bundle (warnings for failures)
        ClientLog.shared.mirror = { event, data in
            let failed = (data["ok"] as? Bool) == false || event.contains("gaveup") || event.contains("worlddoubt") || data["error"] != nil
            let json = (try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            DiagLog.shared.log(failed ? .warning : .info, "client", "\(event) \(json)")
        }
        ClientLog.shared.send("ios-start")
    }
}

extension ClientLog {
    /// One localizer answer: no image, only how it went and the camera's map position.
    func localize(_ r: LocalizeResult, phase: String, extra: [String: Any] = [:]) {
        var d: [String: Any] = ["phase": phase, "ok": r.ok, "status": r.status, "ms": Int(r.milliseconds)]
        if let e = r.error { d["error"] = e }
        if let i = r.inliers { d["inliers"] = Int(i) }
        if let m = r.mapId { d["map"] = m }
        if let p = r.position {
            d["x"] = (p.x * 100).rounded() / 100
            d["y"] = (p.y * 100).rounded() / 100
            d["z"] = (p.z * 100).rounded() / 100
        }
        DiagLog.shared.noteLocalize(LocalizeSummary(requestId: r.requestId.isEmpty ? nil : r.requestId, map: r.mapId, status: r.status, ok: r.ok, inliers: r.inliers.map(Int.init),
                                                    latencyMs: Int(r.milliseconds), error: r.error))
        send("ios-localize", d.merging(extra) { a, _ in a })
    }
}
