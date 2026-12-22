import Foundation

/// A floor of a building as the server lists it (GET /buildings).
public struct FloorInfo: Decodable, Hashable, Sendable {
    public let key: String
    public let name: String
    public let number: Int?
    public let elevationM: Double?

    enum CodingKeys: String, CodingKey { case key, name, number, elevationM = "elevation_m" }
}

public enum ExitTurn: Equatable, Sendable { case left, right, straight, back }

/// A lift ride or a staircase on a route, with the floor it ends on and the way to turn after it.
public struct LevelChange: Equatable, Sendable {
    /// "lift", "stairs", "ramp" or "escalator".
    public var kind: String
    public var up: Bool
    /// First and last point of the climb (map frame).
    public var start: Vec3d
    public var end: Vec3d
    /// Floor number it ends on, when the building's floors are known.
    public var toFloor: Int?
    /// Which way to turn on getting off (nil: the route ends there).
    public var exitTurn: ExitTurn?

    /// Names this climb by where it ends: the route is planned again from the visitor's place on
    /// every fix, so its start moves (halfway up the stairs it is under the visitor's feet).
    public var key: String { "\(kind)-\(Int(end.x.rounded()))-\(Int(end.y.rounded()))-\(Int(end.z.rounded()))" }
}

public enum LevelChanges {
    /// A turn smaller than this (degrees) is "straight on"; larger than 155 is "turn back".
    static let straightDeg = 25.0, backDeg = 155.0

    /// The lifts and staircases of a route, in order. Legs of the same kind in a row are one change.
    public static func find(in route: Route, floors: [FloorInfo]) -> [LevelChange] {
        var out: [LevelChange] = []
        var i = 0
        while i < route.legs.count {
            let leg = route.legs[i]
            guard leg.changesLevel, let first = leg.map.first else { i += 1; continue }
            var j = i
            while j + 1 < route.legs.count, route.legs[j + 1].changesLevel, route.legs[j + 1].kind == leg.kind { j += 1 }
            guard let last = route.legs[j].map.last else { i = j + 1; continue }
            let before = i > 0 ? route.legs[i - 1] : nil
            let after = j + 1 < route.legs.count ? route.legs[j + 1] : nil
            // A lift is entered and left facing the same way, so compare the walks around it;
            // stairs: the last flight against the walk after it.
            let inHeading = (leg.kind == "lift" ? before.flatMap { heading($0.map) } : nil)
                ?? heading(route.legs[j].map) ?? before.flatMap { heading($0.map) }
            let outHeading = after.flatMap { heading($0.map, fromStart: true) }
            out.append(LevelChange(kind: leg.kind, up: last.z > first.z, start: first, end: last,
                                   toFloor: floorNumber(atZ: last.z, floors: floors),
                                   exitTurn: turn(from: inHeading, to: outHeading)))
            i = j + 1
        }
        return out
    }

    /// The floor whose elevation is nearest to a height (floors without an elevation are skipped).
    /// With `tolerance` (m), nil when the height is farther than that from every floor: on a staircase,
    /// between floors.
    public static func floorNumber(atZ z: Double, floors: [FloorInfo], tolerance: Double? = nil) -> Int? {
        let best = floors.compactMap { f -> (Int, Double)? in
            guard let n = f.number, let e = f.elevationM else { return nil }
            return (n, abs(e - z))
        }.min { $0.1 < $1.1 }
        guard let best, tolerance.map({ best.1 <= $0 }) ?? true else { return nil }
        return best.0
    }

    /// Direction (degrees, counter-clockwise from map +x) of the last (or first) stretch of a leg
    /// that moves at least 0.3 m along the floor.
    static func heading(_ pts: [Vec3d], fromStart: Bool = false) -> Double? {
        guard pts.count > 1 else { return nil }
        let pairs = Array(zip(pts, pts.dropFirst()))
        for (a, b) in (fromStart ? pairs : pairs.reversed()) {
            let dx = b.x - a.x, dy = b.y - a.y
            if (dx * dx + dy * dy).squareRoot() >= 0.3 { return atan2(dy, dx) * 180 / .pi }
        }
        return nil
    }

    static func turn(from a: Double?, to b: Double?) -> ExitTurn? {
        guard let a, let b else { return nil }
        var d = b - a
        while d > 180 { d -= 360 }
        while d <= -180 { d += 360 }
        if abs(d) < straightDeg { return .straight }
        if abs(d) > backDeg { return .back }
        return d > 0 ? .left : .right
    }

    /// "Ground Floor", "First Floor", "Second Floor"... (floor 1 is the ground floor).
    public static func floorName(_ number: Int) -> String {
        let names = ["Ground", "First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth"]
        return number >= 1 && number <= names.count ? names[number - 1] + " Floor" : "Floor \(number)"
    }
}
