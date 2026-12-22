import Foundation

// Localize one camera frame: OSCP GeoPoseProtocol v2.0 request as webxr/src/vpsClient.ts and
// the Unity SDK (GeoPoseRequest.cs, WaypinClient.cs) send it. The public app sends no API key
// (rate-limited by the server).

/// One camera image: JPEG bytes, its size, and the intrinsics for exactly that image.
public struct CameraReading: Sendable {
    public var jpeg: Data
    public var width: Int, height: Int
    public var k: Intrinsics
    public init(jpeg: Data, width: Int, height: Int, k: Intrinsics) {
        self.jpeg = jpeg; self.width = width; self.height = height; self.k = k
    }
}

public enum GeoPoseRequest {
    public static let contentType = "application/json"
    public static let accept = "application/vnd.oscp+json;version=2.0"

    /// JSON body. The first reading is the one whose pose comes back.
    public static func body(_ readings: [CameraReading], requestId: String, timestampMs: Int64) throws -> Data {
        precondition(!readings.isEmpty, "need at least one camera reading")
        let privacy: [String: Any] = ["dataRetention": [], "dataAcceptableUse": [],
                                      "dataSanitizationApplied": [], "dataSanitizationRequested": []]
        let cams: [[String: Any]] = readings.enumerated().map { i, r in
            ["timestamp": timestampMs, "sensorId": "camera0", "privacy": privacy, "sequenceNumber": i,
             "imageFormat": "JPG", "size": [r.width, r.height], "imageBytes": r.jpeg.base64EncodedString(),
             "imageOrientation": ["mirrored": false, "rotation": 0],
             "params": ["model": "PINHOLE", "modelParams": [r.k.fx, r.k.fy, r.k.cx, r.k.cy],
                        "minMaxDepth": [], "minMaxDisparity": []]]
        }
        let body: [String: Any] = [
            "type": "geopose", "id": requestId, "timestamp": timestampMs,
            "sensors": [["type": "camera", "id": "camera0", "name": "", "model": "", "rigIdentifier": "",
                         "rigRotation": ["x": 0, "y": 0, "z": 0, "w": 1],
                         "rigTranslation": ["x": 0, "y": 0, "z": 0]]],
            "sensorReadings": ["cameraReadings": cams, "geolocationReadings": [], "accelerometerReadings": [],
                               "gyroscopeReadings": [], "magnetometerReadings": [], "wifiReadings": [],
                               "bluetoothReadings": []],
            "priorPoses": [],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }
}

/// Turns a sensor image upright as the screen shows it, with its intrinsics. Port of UprightImage.cs.
/// The ARKit camera image is landscape (home button right); a portrait screen needs `.portrait`
/// (90 degrees clockwise). The maps' features are not rotation invariant: send upright images.
public enum UprightImage {
    public static func size(w: Int, h: Int, _ r: ScreenRotation) -> (width: Int, height: Int) {
        (r == .portrait || r == .portraitUpsideDown) ? (h, w) : (w, h)
    }

    public static func turn(_ k: Intrinsics, w: Int, h: Int, _ r: ScreenRotation) -> Intrinsics {
        let fw = Double(w), fh = Double(h)
        switch r {
        case .portrait: return Intrinsics(fx: k.fy, fy: k.fx, cx: fh - k.cy, cy: k.cx)
        case .landscapeRight: return Intrinsics(fx: k.fx, fy: k.fy, cx: fw - k.cx, cy: fh - k.cy)
        case .portraitUpsideDown: return Intrinsics(fx: k.fy, fy: k.fx, cx: k.cy, cy: fw - k.cx)
        case .landscapeLeft: return k
        }
    }
}

public struct LocalizeResult: Sendable {
    public var ok = false
    public var status = 0
    public var error: String?
    public var requestId = ""
    /// Map that answered.
    public var mapId: String?
    /// Map <- OpenCV camera of the frame sent.
    public var mapFromCv: Mat4d?
    public var inliers: Double?
    public var milliseconds = 0.0

    /// Camera position in the map frame.
    public var position: Vec3d? { mapFromCv?.translation }
}

public final class Localizer: Sendable {
    public let config: WaypinConfig
    let session: URLSession

    public init(config: WaypinConfig = .default, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    /// X-Waypin-<name>, X-Meeneko-<name> and an X-OpenVPS-<name> copy: the public CDN drops the
    /// first two (tested 15 and 25 Nov) and passes only the old X-OpenVPS-* names.
    static func waypinHeaders(_ name: String, _ value: String) -> [(String, String)] {
        [("X-Waypin-" + name, value), ("X-Meeneko-" + name, value), ("X-OpenVPS-" + name, value)]
    }

    func request(body: Data, mapIds: [String], hint: String?) -> URLRequest {
        var req = URLRequest(url: config.localizeURL, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(GeoPoseRequest.contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(GeoPoseRequest.accept, forHTTPHeaderField: "Accept")
        var extra = Localizer.waypinHeaders("Refine-Intrinsics", "false")   // real ARKit intrinsics
        if let ids = Headers.mapIds(mapIds), !mapIds.isEmpty { extra += Localizer.waypinHeaders("Map", ids) }
        if let hint, !hint.isEmpty { extra += Localizer.waypinHeaders("Hint", hint) }
        for (k, v) in extra { req.setValue(v, forHTTPHeaderField: k) }
        return req
    }

    public func localize(_ reading: CameraReading, mapIds: [String] = [], hint: String? = nil) async -> LocalizeResult {
        let id = UUID().uuidString
        var result = LocalizeResult(requestId: id)
        let started = Date()
        do {
            let body = try GeoPoseRequest.body([reading], requestId: id,
                                               timestampMs: Int64(Date().timeIntervalSince1970 * 1000))
            let (data, res) = try await session.data(for: request(body: body, mapIds: mapIds, hint: hint))
            result.milliseconds = Date().timeIntervalSince(started) * 1000
            let http = res as? HTTPURLResponse
            result.status = http?.statusCode ?? 0
            return Localizer.parse(data, status: result.status, into: result,
                                   headerMap: http?.value(forHTTPHeaderField: "X-Waypin-Map")
                                       ?? http?.value(forHTTPHeaderField: "X-Meeneko-Map")
                                       ?? http?.value(forHTTPHeaderField: "X-Map-Id"))
        } catch {
            result.milliseconds = Date().timeIntervalSince(started) * 1000
            result.error = "network error: \(error.localizedDescription)"
            return result
        }
    }

    /// Reads the answer: poses[0].pose is OpenCV camera -> map (t, q).
    static func parse(_ data: Data, status: Int, into base: LocalizeResult, headerMap: String? = nil) -> LocalizeResult {
        var r = base
        r.status = status
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let poses = json["poses"] as? [[String: Any]], let pose = poses.first?["pose"] as? [String: Any],
              let t = pose["t"] as? [String: Double], let q = pose["q"] as? [String: Double],
              let tx = t["x"], let ty = t["y"], let tz = t["z"],
              let qx = q["x"], let qy = q["y"], let qz = q["z"], let qw = q["w"] else {
            r.error = (json["ERROR"] as? String) ?? "HTTP \(status)"
            return r
        }
        r.ok = true
        r.mapFromCv = .fromTranslationRotation(Vec3d(tx, ty, tz), Quatd(qx, qy, qz, qw))
        r.mapId = (json["map_id"] as? String) ?? headerMap
        r.inliers = (json["inliers"] as? NSNumber)?.doubleValue
        return r
    }
}
