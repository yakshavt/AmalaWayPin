import Foundation

// POST /v1/venues/{venue}/routes with a start in the VPS map's frame and vps_map set: the server
// routes on the release's walk graph and sends every leg back in that map's frame ("map").
// Port of Routes.cs.

/// One stretch of a route: walk, stairs, lift, ramp, ...
public struct RouteLeg: Sendable {
    public var kind: String
    public var lengthM: Double
    /// The leg's line in the map frame (floor level).
    public var map: [Vec3d]
    public var changesLevel: Bool { ["stairs", "lift", "ramp", "escalator"].contains(kind) }
}

public struct Route: Sendable {
    public var destinationKey: String?
    public var destinationName: String?
    /// The ward the route ends at when the room itself has no entrance on the map yet.
    public var via: String?
    /// Floor key the server started on.
    public var fromFloor: String?
    public var profile: String?
    public var totalM: Double
    public var levelChanges: Int
    public var legs: [RouteLeg]

    /// The whole route as one line in the map frame (repeated joins removed).
    public func points() -> [Vec3d] {
        var pts: [Vec3d] = []
        for leg in legs {
            for p in leg.map where pts.isEmpty || (pts[pts.count - 1] - p).length > 1e-3 { pts.append(p) }
        }
        return pts
    }
}

public enum RouteError: Error, Equatable { case notAnObject, legWithoutMapLine }

public enum Routes {
    /// Phone height above the floor (m): a camera position minus this is the floor point to route from.
    public static let phoneHeight = 1.4

    /// - fromMap: start, map frame, at floor level (camera position minus phoneHeight).
    /// - destination: destination key.
    /// - vpsMap: the map the start is in.
    /// - profile: "default", or e.g. "step_free" when the venue has one.
    /// - floor: floor key if known; else the server takes the floor the start stands on.
    public static func requestBody(fromMap: Vec3d, destination: String, vpsMap: String,
                                   profile: String = "default", floor: String? = nil) throws -> Data {
        var from: [String: Any] = ["map": [fromMap.x, fromMap.y, fromMap.z]]
        if let floor, !floor.isEmpty { from["floor"] = floor }
        let body: [String: Any] = [
            "from": from,
            "to": ["destination": destination],
            "profile": profile.isEmpty ? "default" : profile,
            "vps_map": vpsMap,
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// The route answer. Throws when a leg has no map line (a server without vps_map support).
    public static func parse(_ data: Data) throws -> Route {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RouteError.notAnObject }
        let dest = o["destination"] as? [String: Any]
        var legs: [RouteLeg] = []
        for item in o["legs"] as? [[String: Any]] ?? [] {
            guard let line = item["map"] as? [[Double]] else { throw RouteError.legWithoutMapLine }
            let pts = line.filter { $0.count >= 2 }.map { Vec3d($0[0], $0[1], $0.count > 2 ? $0[2] : 0) }
            legs.append(RouteLeg(kind: item["kind"] as? String ?? "walk",
                                 lengthM: (item["length_m"] as? NSNumber)?.doubleValue ?? 0, map: pts))
        }
        return Route(destinationKey: dest?["key"] as? String, destinationName: dest?["name"] as? String,
                     via: dest?["via"] as? String, fromFloor: o["from_floor"] as? String,
                     profile: o["profile"] as? String,
                     totalM: (o["total_m"] as? NSNumber)?.doubleValue ?? 0,
                     levelChanges: (o["level_changes"] as? NSNumber)?.intValue ?? 0, legs: legs)
    }

    /// Points every `spacing` m along a line (for arrows or dots), with the heading of each
    /// (degrees from map +x, counter-clockwise).
    public static func along(_ line: [Vec3d], spacing: Double = 1.0) -> [(point: Vec3d, headingDeg: Double)] {
        var out: [(Vec3d, Double)] = []
        var next = 0.0, walked = 0.0
        guard line.count > 1 else { return out }
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let d = b - a
            let len = d.length
            if len < 1e-6 { continue }
            let heading = atan2(d.y, d.x) * 180 / .pi
            while next <= walked + len {
                let f = (next - walked) / len
                out.append((Vec3d(a.x + d.x * f, a.y + d.y * f, a.z + d.z * f), heading))
                next += spacing
            }
            walked += len
        }
        return out
    }
}
