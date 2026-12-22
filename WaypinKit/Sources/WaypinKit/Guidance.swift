import Foundation

// Turn-by-turn guidance while the visitor walks: which manoeuvre is next, how far, and what to say
// about it, once. Port of webxr/src/guidance.ts (AR part; the 2D off-route logic is not needed:
// the route is planned again from the visitor's place every few seconds). No UI, no sound:
// the app shows the banner and plays the clips (docs/plans/turn-by-turn-voice.md).

public struct Maneuver: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case turn, level, arrive }
    public var kind: Kind
    /// Turn: which way, and the way of a second turn close behind it ("Turn left, then right").
    public var left = false
    public var then: Bool?
    public var chained = false
    /// Level change: lift or stairs, up or down, and the height it ends at.
    public var lift = false
    public var up = false
    public var toZ = 0.0
    public var x: Double, y: Double, z: Double
    /// Metres along the route from the visitor to here.
    public var along: Double
}

public enum GuidanceRules {
    /// A change of direction larger than this is a turn (25 degrees).
    public static let turn = 25.0 * .pi / 180
    /// Legs shorter than this (m) only add their length.
    public static let minLeg = 1.0
    /// A climb of at least this (m) is a floor change; less is a slope.
    public static let floorChange = 1.0
    /// Flights split by a landing shorter than this (m) are one climb.
    public static let landing = 6.0
    /// Turns closer than this (m) to the visitor are dropped: the bend where they stand.
    public static let ignoreNear = 2.5
    /// Two turns closer than this (m) are said together: "Turn left, then right".
    public static let merge = 6.0
    /// Two bends the same way this close (m), together at most `cornerMax`, are one turn.
    public static let cornerM = 3.5, cornerMax = 135.0 * .pi / 180
    /// "In 15 metres..." is said once the manoeuvre is this close (m).
    public static let prepare = 18.0
    /// "Turn left" is said once the turn is this close (m), and only when the position is this sure.
    public static let now = 4.0, nowRadius = 3.0
    /// With a radius above this (m) the distance is not said: "Turn left soon".
    public static let soonRadius = 5.0
    /// Stairs and lifts are told this close (m).
    public static let climbNow = 6.0
    /// Closer than this (m) to the destination with no level change left: arrived.
    public static let arrive = 2.5
    /// A manoeuvre that leaves the route this far ahead (m) was not passed: the route changed.
    public static let goneAhead = 8.0
    /// A changed route or a new floor must hold this long (s) before it is said.
    public static let stableSeconds = 2.0
    /// The same manoeuvre: same kind and side, within this distance (m).
    public static let same = 3.0
    /// The height change (m) that makes a route segment a climb (navigation.ts LEVEL_CHANGE).
    public static let levelChange = 0.3
}

/// The route as guidance reads it: a polyline from the visitor's place, with what each segment is.
public struct GuideRoute: Sendable {
    public var points: [Vec3d]
    /// "walk", "stairs", "lift"... per segment (`points.count - 1` entries).
    public var kinds: [String]
    public init(points: [Vec3d], kinds: [String]) { self.points = points; self.kinds = kinds }

    public var length: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
    public var hasTransition: Bool { kinds.contains { $0 != "walk" } }
}

public extension Route {
    /// The part of the route still ahead of `p` (map frame): the nearest place on it, then the rest.
    func ahead(of p: Vec3d) -> GuideRoute {
        var pts: [Vec3d] = [], kinds: [String] = []
        for leg in legs {
            for (i, q) in leg.map.enumerated() {
                if let last = pts.last, (last - q).length < 1e-3 { continue }
                if !pts.isEmpty { kinds.append(leg.kind) }
                pts.append(q)
            }
        }
        guard pts.count > 1 else { return GuideRoute(points: pts, kinds: kinds) }
        var best = 0, bestPoint = pts[0], bestD = Double.infinity
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let abx = b.x - a.x, aby = b.y - a.y, len2 = abx * abx + aby * aby
            let t = len2 < 1e-12 ? 0 : min(1, max(0, ((p.x - a.x) * abx + (p.y - a.y) * aby) / len2))
            let q = Vec3d(a.x + abx * t, a.y + aby * t, a.z + (b.z - a.z) * t)
            let d = hypot(p.x - q.x, p.y - q.y)
            if d < bestD { bestD = d; best = i; bestPoint = q }
        }
        return GuideRoute(points: [bestPoint] + Array(pts[(best + 1)...]), kinds: Array(kinds[best...]))
    }
}

public enum Guide {
    /// The manoeuvres up to the first level change.
    public static func maneuvers(_ route: GuideRoute) -> [Maneuver] {
        let pts = route.points
        var out: [Maneuver] = []
        func climb(_ i: Int) -> Bool { abs(pts[i + 1].z - pts[i].z) > GuidanceRules.levelChange }
        func flat(_ a: Vec3d, _ b: Vec3d) -> Double { hypot(b.x - a.x, b.y - a.y) }
        var along = 0.0
        var heading: Double?
        var last: (index: Int, bend: Double)?
        var i = 0
        while i + 1 < pts.count {
            if climb(i) {
                var j = i
                while j + 1 < pts.count - 1 && climb(j + 1) { j += 1 }
                let a = pts[i]
                var b = pts[j + 1]
                if abs(b.z - a.z) >= GuidanceRules.floorChange {
                    // flights split by a short landing are one climb, to the floor at the end
                    var k = j + 1
                    while k + 1 < pts.count {
                        var run = 0.0, m = k
                        while m + 1 < pts.count && !climb(m) { run += flat(pts[m], pts[m + 1]); m += 1 }
                        if m + 1 >= pts.count || run >= GuidanceRules.landing { break }
                        var n = m
                        while n + 1 < pts.count - 1 && climb(n + 1) { n += 1 }
                        if (pts[n + 1].z > pts[m].z) != (b.z > a.z) { break }
                        b = pts[n + 1]
                        k = n + 1
                    }
                    var m = Maneuver(kind: .level, x: a.x, y: a.y, z: a.z, along: along)
                    m.lift = route.kinds.indices.contains(i) && route.kinds[i] == "lift"
                    m.up = b.z > a.z
                    m.toZ = b.z
                    out.append(m)
                    return merged(out)
                }
                for k in i...j { along += flat(pts[k], pts[k + 1]) }
                i = j + 1
                continue
            }
            let a = pts[i], b = pts[i + 1], len = flat(a, b)
            if len < GuidanceRules.minLeg { along += len; i += 1; continue }
            let h = atan2(b.y - a.y, b.x - a.x)
            if let heading {
                let bend = atan2(sin(h - heading), cos(h - heading))
                if abs(bend) > GuidanceRules.turn && along >= GuidanceRules.ignoreNear {
                    if let l = last, l.index == out.count - 1, out[l.index].kind == .turn,
                       (bend > 0) == out[l.index].left, along - out[l.index].along < GuidanceRules.cornerM,
                       abs(l.bend + bend) <= GuidanceRules.cornerMax {
                        last = (l.index, l.bend + bend)
                    } else {
                        var m = Maneuver(kind: .turn, x: a.x, y: a.y, z: a.z, along: along)
                        m.left = bend > 0
                        out.append(m)
                        last = (out.count - 1, bend)
                    }
                }
            }
            along += len
            heading = h
            i += 1
        }
        if let end = pts.last { out.append(Maneuver(kind: .arrive, x: end.x, y: end.y, z: end.z, along: along)) }
        return merged(out)
    }

    /// The whole route as a list of steps for the Directions sheet: "Walk 12 m", "Turn left", "Take the lift
    /// up to the First Floor", ..., the arrival. Continues after each level change on the next floor.
    public static func steps(_ route: GuideRoute, destination: String, floorOfZ: (Double) -> Int) -> [RouteStep] {
        var steps: [RouteStep] = []
        var rest = route
        var offset = 0.0              // metres from the start of the route to the start of `rest`
        var walked = 0.0              // metres already told as "Walk ..."
        var guardCount = 0
        while rest.points.count > 1, guardCount < 8 {
            guardCount += 1
            let ms = maneuvers(rest)
            for m in ms {
                let at = offset + m.along
                if at - walked >= 1 { steps.append(RouteStep(icon: .walk, text: "Walk \(Int((at - walked).rounded())) m")); walked = at }
                switch m.kind {
                case .turn:
                    steps.append(RouteStep(icon: m.left ? .left : .right,
                                           text: "Turn \(m.left ? "left" : "right")"))
                case .level:
                    let how = m.lift ? "the lift" : "the stairs"
                    steps.append(RouteStep(icon: m.lift ? .lift : .stairs,
                                           text: "Take \(how) \(m.up ? "up" : "down") to the \(LevelChanges.floorName(floorOfZ(m.toZ)))"))
                case .arrive:
                    steps.append(RouteStep(icon: .arrive, text: "You have reached \(destination)"))
                }
            }
            guard let level = ms.last, level.kind == .level else { break }
            // carry on from where the climb ends
            let pts = rest.points
            guard let endIndex = pts.indices.first(where: { $0 > 0 && abs(pts[$0].z - level.toZ) < GuidanceRules.levelChange }),
                  endIndex + 1 < pts.count else { break }
            let before = GuideRoute(points: Array(pts[0...endIndex]), kinds: Array(rest.kinds[0..<endIndex]))
            offset += before.length
            walked = offset
            rest = GuideRoute(points: Array(pts[endIndex...]), kinds: Array(rest.kinds[endIndex...]))
        }
        return steps
    }

    private static func merged(_ ms: [Maneuver]) -> [Maneuver] {
        var ms = ms
        var k = 0
        while k + 1 < ms.count {
            if ms[k].kind == .turn, ms[k + 1].kind == .turn, !ms[k].chained, ms[k + 1].along - ms[k].along < GuidanceRules.merge {
                ms[k].then = ms[k + 1].left
                ms[k + 1].chained = true
            }
            k += 1
        }
        return ms
    }

    /// Metres as said: 5, 10, 15, 20, 30, 40, 50, 75, 100, then by 50. Hides the dot's along-corridor error.
    public static func spokenMetres(_ m: Double) -> Int {
        if m > 100 { return Int((m / 50).rounded()) * 50 }
        let buckets = [5, 10, 15, 20, 30, 40, 50, 75, 100]
        return buckets.min { abs(Double($0) - m) < abs(Double($1) - m) } ?? 5
    }
}

/// One line of the detailed route on the Directions sheet.
public struct RouteStep: Equatable, Sendable {
    public enum Icon: Equatable, Sendable { case walk, left, right, lift, stairs, arrive }
    public var icon: Icon
    public var text: String
    public init(icon: Icon, text: String) { self.icon = icon; self.text = text }
}

// MARK: what to say

public struct SayParams: Equatable, Sendable {
    public var m: Int?
    public var floor: Int?
    public var name: String?
    public init(m: Int? = nil, floor: Int? = nil, name: String? = nil) { self.m = m; self.floor = floor; self.name = name }
}

/// A line to say: its English text with {m} {floor} {name} (the key of voice.json) and the values.
public struct Say: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case start, prepare, now, floor, arrive, reroute }
    public var key: String
    public var params: SayParams
    public var kind: Kind
    /// Vibration pattern in ms, empty for none.
    public var buzz: [Int]
}

/// What the banner shows now.
public struct GuideBanner: Equatable, Sendable {
    public enum Icon: Equatable, Sendable { case left, right, lift, stairs, arrive }
    public var icon: Icon
    public var metres: Int
    /// "3 m, then turn right", "Take the lift up to the First Floor", the place name.
    public var text: String
    /// The voice line for this manoeuvre (key of voice.json and its values), to show it in another language.
    public var key: String?
    public var params = SayParams()
}

public final class Guidance {
    private struct Told { var start = false, prepare = false, now = false }
    private final class Tracked {
        var m: Maneuver
        var told = Told()
        init(_ m: Maneuver) { self.m = m }
    }

    private var tracked: [Tracked] = []
    private var current: Tracked?
    private var spoken: Tracked?
    private var switchedAt = 0.0
    private var silent: [Maneuver] = []
    private var dest: String?
    private var arrived = false
    private var floor: Int?
    private var newFloor: (floor: Int, since: Double)?
    private var last: (m: Maneuver, radius: Double, name: String)?
    private let floorOfZ: (Double) -> Int
    /// The floor the visitor is on now. Separate from `floorOfZ` (the floor a climb ends on): halfway up a
    /// staircase the nearest floor flips too early, so the caller can hold the last floor until the climb ends.
    private let currentFloorOfZ: (Double) -> Int

    public init(floorOfZ: @escaping (Double) -> Int, currentFloorOfZ: ((Double) -> Int)? = nil) {
        self.floorOfZ = floorOfZ
        self.currentFloorOfZ = currentFloorOfZ ?? floorOfZ
    }

    public func reset() {
        tracked = []; current = nil; spoken = nil; silent = []; dest = nil; arrived = false
        floor = nil; newFloor = nil; last = nil
    }

    /// - route: ahead of the visitor, or nil; radius: how sure the position is (m); now: seconds.
    public func update(route: GuideRoute?, radius: Double, now: Double, destination: (id: String, name: String)?,
                       arrived input: Bool = false) -> (banner: GuideBanner?, say: [Say]) {
        let was = arrived && destination?.id == dest
        let out = step(route: route, radius: radius, now: now, destination: destination, arrived: input)
        // arrived: nothing more is said for this destination
        return was ? (out.banner, []) : out
    }

    private func step(route: GuideRoute?, radius: Double, now: Double, destination: (id: String, name: String)?,
                      arrived input: Bool) -> (banner: GuideBanner?, say: [Say]) {
        guard let destination else { reset(); return (nil, []) }
        if destination.id != dest { reset(); dest = destination.id }
        guard let route, route.points.count > 1 else { return (nil, []) }
        let name = destination.name
        var say: [Say] = []

        if input || (route.length < GuidanceRules.arrive && !route.hasTransition) {
            let banner = GuideBanner(icon: .arrive, metres: 0, text: name)
            if !arrived {
                arrived = true
                say.append(Say(key: "You have reached {name}", params: SayParams(name: name), kind: .arrive, buzz: [120, 60, 120]))
            }
            last = nil
            return (banner, say)
        }

        // a new floor, once it holds (the first floor is not said)
        let f = currentFloorOfZ(route.points[0].z)
        if floor == nil { floor = f }
        else if f != floor {
            if newFloor?.floor != f { newFloor = (f, now) }
            if let nf = newFloor, now - nf.since >= GuidanceRules.stableSeconds {
                floor = f
                newFloor = nil
                say.append(Say(key: "You are on floor {floor}.", params: SayParams(floor: f), kind: .floor, buzz: [80]))
                tracked = []; current = nil; spoken = nil
            }
        } else { newFloor = nil }
        if newFloor != nil { return (nil, say) }

        let ms = Guide.maneuvers(route)
        guard let next = ms.first else { return (nil, say) }
        var t = tracked.first { Self.same($0.m, next) }
        if t == nil {
            let n = Tracked(next)
            if silent.contains(where: { Self.same($0, next) }) { n.told = Told(start: true, prepare: true, now: true) }
            tracked.append(n)
            if tracked.count > 20 { tracked.removeFirst() }
            t = n
        }
        guard let t else { return (nil, say) }
        if next.kind == .turn, next.then != nil, ms.count > 1, !silent.contains(where: { Self.same($0, ms[1]) }) {
            silent.append(ms[1])
            if silent.count > 10 { silent.removeFirst() }
        }
        if t !== current { switchedAt = now }
        t.m = next
        current = t
        last = (next, radius, name)
        let banner = Self.banner(next, name: name, floorOfZ: floorOfZ)

        // The manoeuvre last talked about left the route while still well ahead: the route changed, not a
        // turn passed. Said once the new route holds.
        if let told = spoken, told !== t, told.m.along > GuidanceRules.goneAhead, !ms.contains(where: { Self.same($0, told.m) }) {
            if now - switchedAt < GuidanceRules.stableSeconds { return (banner, say) }
            say.append(Say(key: "Route changed.", params: SayParams(), kind: .reroute, buzz: [80]))
        }
        spoken = t
        if let line = lineFor(t, radius: radius, name: name) { say.append(line) }
        return (banner, say)
    }

    private static func same(_ a: Maneuver, _ b: Maneuver) -> Bool {
        if a.kind != b.kind || hypot(a.x - b.x, a.y - b.y) > GuidanceRules.same || abs(a.z - b.z) > 1.5 { return false }
        if a.kind == .turn { return a.left == b.left }
        return true
    }

    // MARK: words

    struct Lines { var far, coming, soon, at: String; var params: SayParams }

    static func side(_ left: Bool) -> String { left ? "left" : "right" }

    static func lines(_ m: Maneuver, name: String, floorOfZ: (Double) -> Int) -> Lines {
        switch m.kind {
        case .turn:
            let s = side(m.left)
            let at = m.then.map { "Turn \(s), then \(side($0))" } ?? "Turn \(s)"
            return Lines(far: "Walk {m} metres, then turn \(s)", coming: "In {m} metres, turn \(s)", soon: "Turn \(s) soon", at: at, params: SayParams())
        case .level:
            let how = m.lift ? "lift" : "stairs", dir = m.up ? "up" : "down"
            let at = m.lift ? "Take the lift \(dir) to floor {floor}" : (m.up ? "Climb the stairs to floor {floor}" : "Go down the stairs to floor {floor}")
            return Lines(far: "Walk {m} metres, then take the \(how) \(dir) to floor {floor}",
                         coming: "In {m} metres, take the \(how) \(dir) to floor {floor}", soon: at, at: at,
                         params: SayParams(floor: floorOfZ(m.toZ)))
        case .arrive:
            return Lines(far: "Walk {m} metres to {name}", coming: "{name} is {m} metres ahead", soon: "{name} is just ahead",
                         at: "You have reached {name}", params: SayParams(name: name))
        }
    }

    static func banner(_ m: Maneuver, name: String, floorOfZ: (Double) -> Int) -> GuideBanner {
        let metres = max(0, Int(m.along.rounded()))
        let l = lines(m, name: name, floorOfZ: floorOfZ)
        switch m.kind {
        case .turn:
            let s = side(m.left)
            let tail = m.then.map { "turn \(s), then \($0 ? "left" : "right")" } ?? "turn \(s)"
            return GuideBanner(icon: m.left ? .left : .right, metres: metres,
                               text: metres <= 1 ? tail.prefix(1).uppercased() + tail.dropFirst() : "\(metres) m, then \(tail)",
                               key: l.at, params: l.params)
        case .level:
            let floorName = LevelChanges.floorName(floorOfZ(m.toZ))
            let how = m.lift ? "the lift" : "the stairs"
            return GuideBanner(icon: m.lift ? .lift : .stairs, metres: metres,
                               text: "Take \(how) \(m.up ? "up" : "down") to the \(floorName)", key: l.at, params: l.params)
        case .arrive:
            return GuideBanner(icon: .arrive, metres: metres, text: name)
        }
    }

    /// The one line due for this manoeuvre now, if any; each is said at most once.
    private func lineFor(_ t: Tracked, radius: Double, name: String) -> Say? {
        let m = t.m, a = m.along, l = Self.lines(m, name: name, floorOfZ: floorOfZ)
        let buzzAt = m.kind == .turn ? (m.left ? [60, 60, 60] : [60, 60, 60, 60, 60]) : [80]
        func p(_ metres: Int? = nil) -> SayParams { var x = l.params; x.m = metres; return x }
        let atClose = m.kind == .level ? GuidanceRules.climbNow : GuidanceRules.now
        if !t.told.start {
            t.told.start = true
            if a > GuidanceRules.prepare { return Say(key: l.far, params: p(Guide.spokenMetres(a)), kind: .start, buzz: []) }
        }
        if m.kind == .arrive {
            if !t.told.prepare && a <= GuidanceRules.prepare {
                t.told.prepare = true; t.told.now = true
                return radius > GuidanceRules.soonRadius || a <= GuidanceRules.now
                    ? Say(key: l.soon, params: p(), kind: .prepare, buzz: [80])
                    : Say(key: l.coming, params: p(Guide.spokenMetres(a)), kind: .prepare, buzz: [80])
            }
            return nil
        }
        if !t.told.now && a <= atClose {
            t.told.prepare = true; t.told.now = true
            if m.kind == .level || radius <= GuidanceRules.nowRadius { return Say(key: l.at, params: p(), kind: .now, buzz: buzzAt) }
            return Say(key: l.soon, params: p(), kind: .prepare, buzz: [80])
        }
        if !t.told.prepare && a <= GuidanceRules.prepare {
            t.told.prepare = true
            if radius > GuidanceRules.soonRadius && m.kind != .level { return Say(key: l.soon, params: p(), kind: .prepare, buzz: [80]) }
            return Say(key: l.coming, params: p(Guide.spokenMetres(a)), kind: .prepare, buzz: [80])
        }
        return nil
    }

    /// The lines a clip could be needed for from the next manoeuvre (to fetch them ahead of time).
    public func upcomingLines(route: GuideRoute, name: String) -> [Say] {
        var out: [Say] = []
        for m in Guide.maneuvers(route).prefix(2) {
            let l = Self.lines(m, name: name, floorOfZ: floorOfZ)
            for key in [l.at, l.soon] { out.append(Say(key: key, params: l.params, kind: .now, buzz: [])) }
            for metres in [5, 10, 15, 20] { out.append(Say(key: l.coming, params: { var x = l.params; x.m = metres; return x }(), kind: .prepare, buzz: [])) }
        }
        return out
    }
}
