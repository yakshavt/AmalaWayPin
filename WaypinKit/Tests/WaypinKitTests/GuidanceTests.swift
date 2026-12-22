import XCTest
@testable import WaypinKit

final class GuidanceTests: XCTestCase {
    private func route(_ pts: [[Double]], kinds: [String]? = nil) -> GuideRoute {
        let p = pts.map { Vec3d($0[0], $0[1], $0.count > 2 ? $0[2] : 0) }
        return GuideRoute(points: p, kinds: kinds ?? Array(repeating: "walk", count: p.count - 1))
    }

    // MARK: manoeuvres

    func testLeftTurnThenArrival() {
        // 20 m east, then 20 m north: a left turn at 20 m, arrival at 40 m
        let ms = Guide.maneuvers(route([[0, 0], [20, 0], [20, 20]]))
        XCTAssertEqual(ms.map(\.kind), [.turn, .arrive])
        XCTAssertTrue(ms[0].left)
        XCTAssertEqual(ms[0].along, 20, accuracy: 1e-9)
        XCTAssertEqual(ms[1].along, 40, accuracy: 1e-9)
    }

    func testRightTurnAndTheBendUnderTheVisitorIsIgnored() {
        let ms = Guide.maneuvers(route([[0, 0], [1.5, 0], [1.5, -10], [11.5, -10]]))   // bend at 1.5 m: where the visitor stands
        XCTAssertEqual(ms.first?.kind, .turn)
        XCTAssertTrue(ms[0].left)                           // east -> south -> east: the second bend turns left
        XCTAssertEqual(ms[0].along, 11.5, accuracy: 1e-9)   // the second bend, not the first (a right turn at 1.5 m)
    }

    func testTwoCloseTurnsAreSaidTogether() {
        let ms = Guide.maneuvers(route([[0, 0], [20, 0], [20, 4], [26, 4]]))   // left at 20 m, right at 24 m
        XCTAssertEqual(ms[0].then, false)                 // left, then right
        XCTAssertTrue(ms[1].chained)
    }

    func testBendsTheSameWayCloseTogetherAreOneCorner() {
        // two 45 degree bends 2 m apart = one 90 degree corner
        let ms = Guide.maneuvers(route([[0, 0], [20, 0], [22, 2], [22, 12]]))
        XCTAssertEqual(ms.filter { $0.kind == .turn }.count, 1)
    }

    func testLiftComesBeforeAnythingAfterIt() {
        let r = route([[0, 0, 0], [10, 0, 0], [10, 0, 4.1], [10, 8, 4.1]], kinds: ["walk", "lift", "walk"])
        let ms = Guide.maneuvers(r)
        XCTAssertEqual(ms.map(\.kind), [.level])
        XCTAssertTrue(ms[0].lift)
        XCTAssertTrue(ms[0].up)
        XCTAssertEqual(ms[0].along, 10, accuracy: 1e-9)
        XCTAssertEqual(ms[0].toZ, 4.1, accuracy: 1e-9)
    }

    func testFlightsSplitByAShortLandingAreOneClimb() {
        // 0 -> 2 m, a 3 m landing, then 2 -> 4.1 m: one climb to 4.1 (the landing is not a floor)
        let r = route([[0, 0, 0], [0, 4, 2], [0, 7, 2], [0, 11, 4.1]], kinds: ["stairs", "walk", "stairs"])
        let ms = Guide.maneuvers(r)
        XCTAssertEqual(ms.count, 1)
        XCTAssertEqual(ms[0].toZ, 4.1, accuracy: 1e-9)
    }

    func testDetailedRouteAcrossAFloor() {
        // walk 10 m east, turn left, walk 10 m, lift up (4.1 m), then walk 8 m to the destination
        let r = route([[0, 0, 0], [10, 0, 0], [10, 10, 0], [10, 10, 4.1], [10, 18, 4.1]],
                      kinds: ["walk", "walk", "lift", "walk"])
        let steps = Guide.steps(r, destination: "Pharmacy", floorOfZ: { $0 > 2 ? 2 : 1 })
        XCTAssertEqual(steps.map(\.text), ["Walk 10 m", "Turn left", "Walk 10 m", "Take the lift up to the First Floor",
                                           "Walk 8 m", "You have reached Pharmacy"])
        XCTAssertEqual(steps.map(\.icon), [.walk, .left, .walk, .lift, .walk, .arrive])
    }

    func testDetailedRouteOnOneFloor() {
        let steps = Guide.steps(route([[0, 0], [30, 0]]), destination: "Lab", floorOfZ: { _ in 1 })
        XCTAssertEqual(steps.map(\.text), ["Walk 30 m", "You have reached Lab"])
    }

    func testSpokenMetres() {
        XCTAssertEqual(Guide.spokenMetres(17.4), 15)
        XCTAssertEqual(Guide.spokenMetres(18), 20)
        XCTAssertEqual(Guide.spokenMetres(4), 5)
        XCTAssertEqual(Guide.spokenMetres(130), 150)
        XCTAssertEqual(Guide.spokenMetres(100), 100)
    }

    func testRouteAheadDropsWhatWasWalked() {
        let legs = [RouteLeg(kind: "walk", lengthM: 20, map: [Vec3d(0, 0, 0), Vec3d(20, 0, 0)]),
                    RouteLeg(kind: "walk", lengthM: 20, map: [Vec3d(20, 0, 0), Vec3d(20, 20, 0)])]
        let r = Route(destinationKey: nil, destinationName: nil, via: nil, fromFloor: nil, profile: nil, totalM: 40, levelChanges: 0, legs: legs)
        let g = r.ahead(of: Vec3d(8, 1, 0))
        XCTAssertEqual(g.points.first?.x ?? 0, 8, accuracy: 1e-9)
        XCTAssertEqual(g.points.count, 3)
        XCTAssertEqual(g.length, 32, accuracy: 1e-9)
    }

    // MARK: saying it

    private func guidance() -> Guidance { Guidance(floorOfZ: { $0 > 2 ? 2 : 1 }) }
    private let dest = (id: "d", name: "Pharmacy")

    func testFarThenComingThenNow() {
        let g = guidance()
        var said: [String] = []
        // the visitor walks east along y = 0; the left turn is at x = 40
        for x in stride(from: 0.0, through: 40, by: 1) {
            let r = route([[x, 0], [40, 0], [40, 30]])
            let out = g.update(route: r, radius: 1.5, now: x, destination: dest)
            said += out.say.map { GuidanceText.speak(.en, key: $0.key, params: $0.params) ?? $0.key }
        }
        // 40 m away: far line; 18 m: "In twenty metres" (18 is said as 20); 4 m: now; then the turn is
        // passed and the next thing is the arrival, 30 m ahead.
        XCTAssertEqual(said, ["Walk forty metres, then turn left.", "In twenty metres, turn left.", "Turn left.",
                              "Walk thirty metres to your destination."])
    }

    func testEachLineIsSaidOnce() {
        let g = guidance()
        var count = 0
        for _ in 0..<5 {
            count += g.update(route: route([[0, 0], [40, 0], [40, 30]]), radius: 1.5, now: 0, destination: dest).say.count
        }
        XCTAssertEqual(count, 1)
    }

    func testUnsurePositionSaysSoonNotMetres() {
        let g = guidance()
        _ = g.update(route: route([[10, 0], [40, 0], [40, 30]]), radius: 8, now: 0, destination: dest)       // the "far" line
        let out = g.update(route: route([[25, 0], [40, 0], [40, 30]]), radius: 8, now: 1, destination: dest)  // 15 m: prepare
        XCTAssertEqual(out.say.first?.key, "Turn left soon")
    }

    func testArrivalIsSaidOnceAndThenNothing() {
        let g = guidance()
        let near = route([[0, 0], [1.5, 0]])
        let first = g.update(route: near, radius: 1.5, now: 0, destination: dest)
        XCTAssertEqual(first.say.map(\.key), ["You have reached {name}"])
        XCTAssertEqual(first.banner?.icon, .arrive)
        XCTAssertTrue(g.update(route: near, radius: 1.5, now: 1, destination: dest).say.isEmpty)
    }

    func testNewFloorIsSaidOnlyAfterItHolds() {
        let g = guidance()
        _ = g.update(route: route([[0, 0, 0], [30, 0, 0]]), radius: 1.5, now: 0, destination: dest)   // floor 1: not said
        let up = route([[30, 0, 4.1], [60, 0, 4.1]])
        XCTAssertTrue(g.update(route: up, radius: 1.5, now: 1, destination: dest).say.isEmpty)           // not yet sure
        let out = g.update(route: up, radius: 1.5, now: 3.5, destination: dest)
        XCTAssertEqual(out.say.first?.key, "You are on floor {floor}.")
        XCTAssertEqual(out.say.first?.params.floor, 2)
    }

    /// 30 Nov 12:34: halfway up a staircase the nearest floor flipped to floor 2 and the climb was said twice.
    func testHalfwayUpTheStairsIsNotANewFloor() {
        let floors = [FloorInfo(key: "b/1", name: "1", number: 1, elevationM: 0), FloorInfo(key: "b/2", name: "2", number: 2, elevationM: 4.09)]
        var last = 1
        let g = Guidance(floorOfZ: { LevelChanges.floorNumber(atZ: $0, floors: floors) ?? 1 },
                         currentFloorOfZ: { z in
                             if let n = LevelChanges.floorNumber(atZ: z, floors: floors, tolerance: 0.8) { last = n }
                             return last
                         })
        func stairs(from z: Double) -> GuideRoute { route([[0, 0, z], [0, 8, 4.1], [0, 20, 4.1]], kinds: ["stairs", "walk"]) }
        var said: [String] = []
        for (i, z) in [0.0, 0.3, 2.2, 2.8, 3.5].enumerated() {      // the visitor climbs; the route is planned from where they are
            said += g.update(route: stairs(from: z), radius: 1.5, now: Double(i) * 3, destination: dest).say.map(\.key)
        }
        XCTAssertFalse(said.contains("You are on floor {floor}."), "\(said)")
        let top = g.update(route: route([[0, 8, 4.1], [0, 20, 4.1]]), radius: 1.5, now: 20, destination: dest)
        XCTAssertTrue(top.say.map(\.key).contains("You are on floor {floor}.") || g.update(route: route([[0, 9, 4.1], [0, 20, 4.1]]), radius: 1.5, now: 23, destination: dest).say.map(\.key).contains("You are on floor {floor}."))
        XCTAssertEqual(LevelChanges.floorNumber(atZ: 2.0, floors: floors, tolerance: 0.8), nil)
        XCTAssertEqual(LevelChanges.floorNumber(atZ: 3.9, floors: floors, tolerance: 0.8), 2)
    }

    func testBannerText() {
        let g = guidance()
        let out = g.update(route: route([[0, 0], [3, 0], [3, 20]]), radius: 1.5, now: 0, destination: dest)
        XCTAssertEqual(out.banner?.text, "3 m, then turn left")
        XCTAssertEqual(out.banner?.icon, .left)
    }

    // MARK: the words (voice.json from the web app)

    func testEnglishLines() {
        XCTAssertEqual(GuidanceText.speak(.en, key: "In {m} metres, turn left", params: SayParams(m: 15)), "In fifteen metres, turn left.")
        XCTAssertEqual(GuidanceText.speak(.en, key: "Take the lift up to floor {floor}", params: SayParams(floor: 2)), "Take the lift up to floor two.")
        XCTAssertEqual(GuidanceText.speak(.en, key: "You have reached {name}", params: SayParams(name: "Cafeteria")), "You have reached Cafeteria.")
    }

    func testAPlaceWithoutASpokenNameIsYourDestination() {
        XCTAssertEqual(GuidanceText.speak(.en, key: "You have reached {name}", params: SayParams(name: "Some New Place")), "You have reached your destination.")
    }

    func testMissingWordsGiveNoVoice() {
        XCTAssertNil(GuidanceText.speak(.en, key: "In {m} metres, turn left", params: SayParams(m: 17)))   // 17 is not a bucket
        XCTAssertNil(GuidanceText.speak(.en, key: "No such line"))
    }

    func testEveryLineHasAllFourLanguages() {
        for key in GuidanceText.keys where !key.contains("{m}") && !key.contains("{floor}") && !key.contains("{name}") {
            for lang in GuidanceText.Lang.allCases {
                XCTAssertNotNil(GuidanceText.speak(lang, key: key), "\(lang) \(key)")
            }
        }
    }

    func testEveryLineTheGuidanceCanSayHasWordsInEnglish() {
        for key in ["Turn left", "Turn right", "Turn left, then right", "Turn right, then left", "Turn left, then left", "Turn right, then right",
                    "Turn left soon", "Turn right soon", "In {m} metres, turn left", "Walk {m} metres, then turn right",
                    "Climb the stairs to floor {floor}", "Go down the stairs to floor {floor}", "{name} is just ahead",
                    "{name} is {m} metres ahead", "Walk {m} metres to {name}", "Route changed.", "You are on floor {floor}."] {
            XCTAssertTrue(GuidanceText.keys.contains(key), key)
        }
    }
}
