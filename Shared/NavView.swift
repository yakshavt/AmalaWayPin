import SwiftUI
import ARKit
import WaypinKit

func arMatrix(_ m: simd_float4x4) -> Mat4d {
    let c = m.columns
    return Mat4d([c.0.x, c.1.x, c.2.x, c.3.x,
                  c.0.y, c.1.y, c.2.y, c.3.y,
                  c.0.z, c.1.z, c.2.z, c.3.z,
                  c.0.w, c.1.w, c.2.w, c.3.w].map(Double.init))
}

/// Guides the visitor to a destination: finds where they are, gets the route from our server,
/// puts it into ARKit's world and keeps the alignment right with a new fix every few seconds.
@MainActor @Observable
final class NavModel {
    enum Phase { case finding, navigating, arrived, failed }

    var phase: Phase = .finding
    var banner = tr("Finding where you are...")
    var detail = tr("Hold your phone up and look at the walls and corridor.")
    /// The route in ARKit's world (floor level), and a counter that changes when it does.
    var routeAR: [Vec3d] = []
    var routeVersion = 0
    /// Metres to go, 0...1 of the way done, and how far (radians, + = right) the next stretch of
    /// the route is from where the phone points: for the round arrow button.
    var metresLeft: Double?
    /// The pin at the destination shows only when it can really be in sight: under 15 m of route
    /// left and the way nearly straight. Further away it would be drawn through walls and floors
    /// (this phone has no depth sensor to hide it).
    var markerVisible = false
    var progress = 0.0
    var turnAngle = 0.0
    var voiceOn: Bool = UserDefaults.standard.object(forKey: "guideVoice") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceOn, forKey: "guideVoice") }
    }
    private var initialTotal = 0.0
    private let startedAt = Date()
    /// The lift or staircase just ahead, shown as a pop-up until the visitor taps Reached (or is
    /// already on the new floor).
    var pending: LevelChange?
    private var levelChanges: [LevelChange] = []
    private var dismissed: Set<String> = []
    private var buildings: [Building] = []
    private var floors: [FloorInfo] = []

    /// The turn banner ("3 m, then turn right"), and the guidance that decides what to say and when.
    var turn: GuideBanner?
    private var routeObj: Route?
    private var lastFloor: Int?

    /// The floor the visitor is on: the one whose height is within 0.8 m, else the last one (on a staircase,
    /// between floors). 30 Nov 12:34: "You are on floor two" was said halfway up, and "Climb the stairs" twice.
    private func heldFloor(atZ z: Double) -> Int {
        if let n = LevelChanges.floorNumber(atZ: z, floors: floors, tolerance: 0.8) { lastFloor = n; return n }
        return lastFloor ?? LevelChanges.floorNumber(atZ: z, floors: floors) ?? 1
    }
    @ObservationIgnored private var guide = Guidance(floorOfZ: { _ in 1 })
    private let lang: GuidanceText.Lang

    let destination: Destination
    private let api = WaypinAPI()
    private let localizer = Localizer()
    private var mapIds: [String] = []
    private var vpsMap: String?
    private var arFromMap: Mat4d?
    private var candidate: Mat4d?
    /// The last accepted alignments (one per fix), averaged into `arFromMap`.
    private var recent: [Mat4d] = []
    private var agreed = 0
    private var routeMap: [Vec3d] = []
    private var replanStart: Vec3d?
    private var plannedTotal = 0.0
    private var busy = false
    private var gate = SteadyGate()
    /// Where the localizer is told to search once the visitor is found (their tracked position, their floor).
    private var hints = HintPolicy()
    private var misses = 0
    private var lastSent = Date.distantPast
    private var lastTrack = Date.distantPast

    /// Closer than this (m) to the end of the route: arrived (same as the web app's ARRIVE).
    private static let arrive = 2.5
    private static let strongInliers = 120.0
    private static let weakestInliers = 30.0

    /// Starting from the position found at the start (the AR camera has kept running since), the route is
    /// asked for on the first frame and the arrows appear at once; without one, the visitor is found first.
    private var needsFirstPlan = false
    private var startNote: [String: Any] = [:]
    /// Told whenever the alignment is corrected, so a later walk can start from the newest one.
    var onAlign: ((Mat4d) -> Void)?

    /// The server's route profile: "default" or "step-free".
    private let profile: String

    init(destination: Destination, start: ArFix? = nil, profile: String = "default", language: AppLanguage = .english) {
        self.destination = destination
        self.profile = profile
        self.lang = ClipSpeaker.lang(language)
        guide = Guidance(floorOfZ: { [weak self] z in
            LevelChanges.floorNumber(atZ: z, floors: self?.floors ?? []) ?? 1
        }, currentFloorOfZ: { [weak self] z in self?.heldFloor(atZ: z) ?? 1 })
        var why: [String: Any] = ["dest": destination.key, "haveFix": start != nil]
        if let start {
            why["ageS"] = Int(Date().timeIntervalSince(start.at))
            why["sameWorld"] = start.sameWorld
            why["valid"] = start.isValid
        }
        startNote = why   // sent once from prepare(): SwiftUI builds this object again on every redraw
        if let start, start.isValid {
            arFromMap = start.arFromMap
            recent = [start.arFromMap]
            vpsMap = start.vpsMap
            mapIds = start.mapIds
            buildings = start.buildings
            alignGeneration = start.generation
            // The AR world changed since the fix was found (the camera was interrupted, or tracking was
            // lost): the saved alignment can be metres off (30 Nov 12:08: 6.3 m). Then no route is drawn from
            // it; the first strong localizer answer replaces it outright.
            worldDoubt = !start.sameWorld
            needsFirstPlan = !worldDoubt
            banner = worldDoubt ? tr("Finding where you are...") : tr("Preparing your route...")
            detail = worldDoubt ? tr("Hold your phone up and look at the walls and corridor.") : tr("Follow the arrows")
        }
    }

    /// The AR world generation the alignment was last confirmed under, and whether it may have changed since.
    private var alignGeneration = 0
    private var worldDoubt = false

    func prepare(poster: Poster?) async {
        ClientLog.shared.send("ios-navinit", startNote)
        guard mapIds.isEmpty else { return }
        do {
            let buildings = try await api.buildings().filter { $0.vpsMap != nil }
            self.buildings = buildings
            let first = buildings.first { $0.key == poster?.building }
            let ordered = ([first].compactMap { $0 } + buildings.filter { $0.key != first?.key })
            mapIds = Array(ordered.compactMap(\.vpsMap).prefix(Headers.maxMapCandidates))
            if mapIds.isEmpty { fail(tr("Navigation is not available right now."), tr("Please try again later.")) }
        } catch {
            fail(tr("Could not reach the navigation server."), tr("Check your connection and try again."))
        }
    }

    private func fail(_ title: String, _ more: String) {
        phase = .failed
        banner = title
        detail = more
    }

    /// "Reached": the visitor says they are on the new floor.
    func reached(_ c: LevelChange) {
        dismissed.insert(c.key)
        pending = nil
    }

    func retry() {
        phase = .finding
        banner = tr("Finding where you are...")
        detail = tr("Hold your phone up and look at the walls and corridor.")
        arFromMap = nil; candidate = nil; recent = []; agreed = 0; misses = 0; routeAR = []; routeVersion += 1
        initialTotal = 0; progress = 0; metresLeft = nil
    }

    /// Every ARKit frame.
    func offer(_ frame: ARFrame) {
        let now = Date()
        let camAr = arMatrix(frame.camera.transform)
        if needsFirstPlan, let a = arFromMap {
            needsFirstPlan = false
            let here = ArAlign.mapPoint(camAr.translation, arFromMap: a)
            ClientLog.shared.send("ios-navstart", ["dest": destination.key, "fromFix": true])
            Task { await replan(from: here) }
        }
        if now.timeIntervalSince(lastTrack) > 0.4 { lastTrack = now; track(camAr) }
        // Send only while the view is not turning fast (a blurred photo is answered "could not localize");
        // 3 s later than the normal pace, send anyway.
        let steady = gate.update(time: now.timeIntervalSinceReferenceDate,
                                 forward: SIMD3(-frame.camera.transform.columns.2.x, -frame.camera.transform.columns.2.y,
                                                -frame.camera.transform.columns.2.z))
        let wait = (arFromMap == nil || worldDoubt) ? 1.5 : 3.0
        let since = now.timeIntervalSince(lastSent)
        guard phase == .finding || phase == .navigating, !busy, !mapIds.isEmpty,
              since >= wait, steady || since >= wait + 3 else { return }
        busy = true
        lastSent = now
        let generation = ARHost.shared.generation
        let data = FrameData(buffer: frame.capturedImage, intrinsics: frame.camera.intrinsics,
                             resolution: frame.camera.imageResolution, transform: frame.camera.transform)
        let ids = vpsMap.map { [$0] } ?? mapIds
        // The search hint (X-Waypin-Hint): around where tracking puts the phone, on its floor. None before the
        // first fix, while the AR world is in doubt, or after two hinted requests failed in a row.
        var hint: String?
        if let a = arFromMap, !worldDoubt, let h = hints.next(tracked: ArAlign.mapPoint(camAr.translation, arFromMap: a)) {
            hint = Headers.hint(h)
        }
        let hinted = hint != nil
        Task {
            let reading = await Task.detached { makeReading(data) }.value
            if let reading {
                let result = await localizer.localize(reading, mapIds: ids, hint: hint)
                hints.result(ok: result.ok, hinted: hinted)
                await handle(result, camAr: arMatrix(data.transform), generation: generation, hinted: hinted)
            }
            busy = false
        }
    }

    /// Where the visitor is now, and whether they have arrived.
    private func track(_ camAr: Mat4d) {
        // ARKit lost tracking or was interrupted since the alignment was confirmed: the world may have moved
        // (3.8 m after an interruption, 6.3 m after tracking loss, in the 30 Nov tests). Hide the arrows
        // rather than draw them in the wrong place, and take the next strong fix as the new alignment.
        if arFromMap != nil, !worldDoubt, ARHost.shared.generation != alignGeneration, phase == .navigating || phase == .finding {
            worldDoubt = true
            routeAR = []
            routeVersion += 1
            ClientLog.shared.send("ios-worlddoubt", ["generation": ARHost.shared.generation, "alignGeneration": alignGeneration])
        }
        if worldDoubt { return }
        guard phase == .navigating, let a = arFromMap, let end = routeMap.last else { return }
        let pos = ArAlign.mapPoint(camAr.translation, arFromMap: a)
        let dx = end.x - pos.x, dy = end.y - pos.y
        if (dx * dx + dy * dy).squareRoot() < Self.arrive, abs(end.z - (pos.z - Routes.phoneHeight)) < 1.5 {
            phase = .arrived
            ClientLog.shared.send("ios-arrived", ["dest": destination.key, "name": destination.name,
                                                  "seconds": Int(Date().timeIntervalSince(startedAt))])
            // "You have reached ...", once (the guidance says nothing more for this destination)
            let out = guide.update(route: routeObj?.ahead(of: pos), radius: 2, now: Date().timeIntervalSinceReferenceDate,
                                   destination: (destination.key, destination.name), arrived: true)
            for s in out.say { ClipSpeaker.shared.say(s, lang: lang, enabled: voiceOn) }
            turn = nil
            banner = tr("You have arrived")
            detail = destination.name
            metresLeft = 0
            progress = 1
            return
        }
        // Lift or stairs just ahead (within 6 m of its start on this floor): show the pop-up; it goes
        // away on Reached, or by itself once the phone is on the new floor.
        let floorZ = pos.z - Routes.phoneHeight
        if let c = levelChanges.first(where: { !dismissed.contains($0.key) }) {
            let sx = c.start.x - pos.x, sy = c.start.y - pos.y
            let near = (sx * sx + sy * sy).squareRoot() < 6 && abs(c.start.z - floorZ) < 1.5
            if abs(c.end.z - floorZ) < 1.0 { dismissed.insert(c.key); pending = nil }
            else if near {
                if pending?.key != c.key {
                    var d: [String: Any] = ["kind": c.kind, "up": c.up]
                    if let f = c.toFloor { d["toFloor"] = f }
                    if let t = c.exitTurn { d["turn"] = "\(t)" }
                    ClientLog.shared.send("ios-levelchange", d)
                }
                pending = c
            }
            else if pending?.key == c.key { pending = nil }
        }
        // Turn-by-turn: the next manoeuvre from where the visitor is on the route, shown in the banner and
        // said once (Guidance). The position is as sure as the last fix, a metre or two.
        if let route = routeObj {
            let out = guide.update(route: route.ahead(of: pos), radius: 2, now: Date().timeIntervalSinceReferenceDate,
                                   destination: (destination.key, destination.name))
            turn = out.banner
            for s in out.say { ClipSpeaker.shared.say(s, lang: lang, enabled: voiceOn) }
        }
        if let s = replanStart {
            let walked = ((pos.x - s.x) * (pos.x - s.x) + (pos.y - s.y) * (pos.y - s.y)).squareRoot()
            let left = max(0, plannedTotal - walked)
            metresLeft = left
            let straight = (dx * dx + dy * dy).squareRoot()
            markerVisible = left < 15 && (left < 1 || straight / left > 0.8) && abs(end.z - (pos.z - Routes.phoneHeight)) < 1.5
            if initialTotal > 0 { progress = min(1, max(0, 1 - left / initialTotal)) }
            banner = tr("To {name}", ["name": destination.name])
            detail = tr("Follow the arrows")
        }
        // The round arrow: where the route goes next (3 m or more ahead) against where the phone points.
        let cam = camAr.translation
        // (ARKit's floor is the x-z plane.) Aim at the place 3 m further along the route from where
        // the phone is on it, never at a part of the route already walked.
        let line = routeAR.map { SIMD2($0.x, $0.z) }
        if let target = RouteAhead.point(on: line, from: SIMD2(cam.x, cam.z), metres: 3) {
            let fx = -camAr[0, 2], fz = -camAr[2, 2]
            let tx = target.x - cam.x, tz = target.y - cam.z
            if tx * tx + tz * tz > 0.01 {
                turnAngle = atan2(fx * tz - fz * tx, fx * tx + fz * tz)
            }
        }
    }

    private func handle(_ r: LocalizeResult, camAr: Mat4d, generation: Int, hinted: Bool) async {
        guard phase == .finding || phase == .navigating else { return }
        ClientLog.shared.localize(r, phase: "nav", extra: ["dest": destination.key, "walkedFix": arFromMap != nil, "hinted": hinted])
        guard r.ok, let pos = r.position, let mapFromCv = r.mapFromCv else {
            misses += 1
            if arFromMap == nil, misses >= 4 { detail = tr("Walk a few steps and point at a corridor, a sign or a poster.") }
            return
        }
        if let v = vpsMap, let m = r.mapId, m != v { return }     // another map answered: not trusted
        let newAlign = ArAlign.arFromMap(arFromCamera: camAr, mapFromCv: mapFromCv)
        let cam = camAr.translation
        func tracked(_ a: Mat4d?) -> Vec3d? { a.map { ArAlign.mapPoint(cam, arFromMap: $0) } }
        // Strong-answer rules from the AR tests (13 Nov): a wrong answer slid along the corridor with
        // 42-105 inliers, every right start or jump had 133+. First fixes and jumps need 120+; a
        // small correction needs at least 30 so a weak answer cannot nudge the arrows.
        let inliers = r.inliers ?? 0
        if worldDoubt {
            // The AR world may have moved: no old alignment to compare with. A strong answer (120+) becomes
            // the alignment at once, with no averaging with the old ones; a weaker one waits.
            guard inliers >= Self.strongInliers else { misses += 1; return }
            var d: [String: Any] = ["verdict": "worldReset", "inliers": Int(inliers)]
            if let old = tracked(arFromMap) {
                let dx = old.x - pos.x, dy = old.y - pos.y
                let metres = (dx * dx + dy * dy).squareRoot()
                d["jumpM"] = (metres * 100).rounded() / 100
            }
            ClientLog.shared.send("ios-fix", d)
            recent = [newAlign]
            arFromMap = newAlign
            alignGeneration = generation
            worldDoubt = false
            hints.reset()
            candidate = nil
            agreed = 0
            if vpsMap == nil { vpsMap = r.mapId }
            onAlign?(newAlign)
            await replan(from: pos)
            return
        }
        var verdict = FixJudge.judge(fix: pos, tracked: tracked(arFromMap), candidateTracked: tracked(candidate), agreed: agreed)
        if (verdict == .first || verdict == .confirmedJump) && inliers < Self.strongInliers { verdict = .held }
        // How far the new fix is from where tracking put the phone (m, along the floor): the number the
        // look-alike guard works on.
        let jump = tracked(arFromMap).map { (($0.x - pos.x) * ($0.x - pos.x) + ($0.y - pos.y) * ($0.y - pos.y)).squareRoot() }
        var fixLog: [String: Any] = ["verdict": "\(verdict)", "inliers": Int(inliers), "agreed": agreed, "averaged": recent.count]
        if let jump { fixLog["jumpM"] = (jump * 100).rounded() / 100 }
        ClientLog.shared.send("ios-fix", fixLog)
        if verdict == .consistent && inliers < Self.weakestInliers { return }
        if verdict == .held, arFromMap == nil { misses += 1; return }
        switch verdict {
        case .first, .consistent, .confirmedJump:
            // A first fix or a jump starts the average again; small corrections join the last three,
            // so one noisy answer moves the arrows by a third of its error.
            if verdict == .consistent { recent = Array((recent + [newAlign]).suffix(3)) } else { recent = [newAlign] }
            arFromMap = ArAlign.average(recent) ?? newAlign
            alignGeneration = generation
            if let a = arFromMap { onAlign?(a) }
            candidate = nil
            agreed = 0
            if vpsMap == nil { vpsMap = r.mapId }
            await replan(from: pos)
        case .agreeing:
            candidate = newAlign
            agreed += 1
        case .held:
            candidate = newAlign
            agreed = 0
        case .offFloor:
            break
        }
    }

    private func replan(from pos: Vec3d) async {
        guard let vps = vpsMap else { return }
        let started = Date()
        do {
            let route = try await api.route(fromMap: Vec3d(pos.x, pos.y, pos.z - Routes.phoneHeight),
                                            destination: destination.key, vpsMap: vps, profile: profile)
            guard let a = arFromMap else { return }
            routeMap = route.points()
            routeObj = route
            floors = buildings.first { $0.vpsMap == vps }?.floors ?? []
            ClipSpeaker.shared.preload(guide.upcomingLines(route: route.ahead(of: pos), name: destination.name), lang: lang)
            plannedTotal = route.totalM
            if initialTotal == 0 { initialTotal = route.totalM }
            replanStart = pos
            routeAR = routeMap.map { a.transformPoint($0) }
            routeVersion += 1
            let floors = buildings.first { $0.vpsMap == vps }?.floors ?? []
            levelChanges = LevelChanges.find(in: route, floors: floors)
            ClientLog.shared.send("ios-route", [
                "ok": true, "dest": destination.key, "name": destination.name, "totalM": route.totalM, "profile": profile,
                "legs": route.legs.map(\.kind), "levelChanges": levelChanges.count, "ms": Int(Date().timeIntervalSince(started) * 1000),
                "points": routeAR.count, "markerRule": "under 15 m, straight, same floor",
            ])
            if phase == .finding {
                phase = .navigating
                banner = tr("To {name}", ["name": destination.name])
                detail = tr("Follow the arrows")
            }
            let kinds = Set(route.legs.filter(\.changesLevel).map(\.kind))
            if phase == .navigating, !kinds.isEmpty {
                detail = "Follow the arrows. This route uses " + kinds.sorted().joined(separator: " and ") + "."
            }
        } catch {
            ClientLog.shared.send("ios-route", ["ok": false, "dest": destination.key, "error": error.localizedDescription,
                                                "ms": Int(Date().timeIntervalSince(started) * 1000)])
            if phase == .finding { fail(tr("Could not find a route."), tr("Try again, or pick another place.")) }
        }
    }
}

