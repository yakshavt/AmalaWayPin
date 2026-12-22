import XCTest
@testable import WaypinKit

final class LevelChangeTests: XCTestCase {
    private let floors = [
        FloorInfo(key: "b/1", name: "Floor 1", number: 1, elevationM: 0),
        FloorInfo(key: "b/2", name: "Floor 2", number: 2, elevationM: 4.09),
    ]

    private func route(_ legs: [(String, [[Double]])]) -> Route {
        Route(destinationKey: nil, destinationName: nil, via: nil, fromFloor: nil, profile: nil, totalM: 0, levelChanges: 0,
              legs: legs.map { RouteLeg(kind: $0.0, lengthM: 0, map: $0.1.map { Vec3d($0[0], $0[1], $0[2]) }) })
    }

    /// The real route lobby -> Administrative office (test API, 30 Nov): straight stairs up along -y,
    /// then the walk carries on along -y: no turn at the top.
    func testStaircaseOfTheLobbyRoute() {
        let r = route([
            ("walk", [[-156.9, 5.8, 0], [-155, 11.4, -0.1]]),
            ("stairs", [[-155, 11.4, -0.1], [-154, 11.4, 0.3]]),
            ("stairs", [[-154, 11.4, 0.3], [-152.8, 8.8, 1.7]]),
            ("stairs", [[-152.8, 8.8, 1.7], [-152.8, 5.5, 3.1]]),
            ("stairs", [[-152.8, 5.5, 3.1], [-152.9, 3.3, 4.0]]),
            ("walk", [[-152.9, 3.3, 4.0], [-152.6, -3.4, 4.1]]),
        ])
        let c = LevelChanges.find(in: r, floors: floors)
        XCTAssertEqual(c.count, 1)                       // four flights in a row are one climb
        XCTAssertEqual(c[0].kind, "stairs")
        XCTAssertTrue(c[0].up)
        XCTAssertEqual(c[0].toFloor, 2)
        XCTAssertEqual(c[0].start, Vec3d(-155, 11.4, -0.1))
        XCTAssertEqual(c[0].end, Vec3d(-152.9, 3.3, 4.0))
        XCTAssertEqual(c[0].exitTurn, .straight)
    }

    func testLiftDownWithTurnRightOnExit() {
        // walk east into the lift, come out and walk south: facing east, south is a right turn
        let r = route([
            ("walk", [[0, 0, 4.1], [10, 0, 4.1]]),
            ("lift", [[10, 0, 4.1], [10, 0, 0]]),
            ("walk", [[10, 0, 0], [10, -8, 0]]),
        ])
        let c = LevelChanges.find(in: r, floors: floors)
        XCTAssertEqual(c.count, 1)
        XCTAssertFalse(c[0].up)
        XCTAssertEqual(c[0].toFloor, 1)
        XCTAssertEqual(c[0].exitTurn, .right)
    }

    func testTurnLeftAndBack() {
        XCTAssertEqual(LevelChanges.turn(from: 0, to: 90), .left)
        XCTAssertEqual(LevelChanges.turn(from: 0, to: -90), .right)
        XCTAssertEqual(LevelChanges.turn(from: 0, to: 170), .back)
        XCTAssertEqual(LevelChanges.turn(from: 170, to: -170), .straight)     // wraps around
        XCTAssertNil(LevelChanges.turn(from: nil, to: 10))
    }

    func testRouteEndingOnTheStairsHasNoTurn() {
        let r = route([("walk", [[0, 0, 0], [5, 0, 0]]), ("stairs", [[5, 0, 0], [5, 6, 4.1]])])
        XCTAssertNil(LevelChanges.find(in: r, floors: floors)[0].exitTurn)
    }

    func testSameFloorRouteHasNoChange() {
        XCTAssertTrue(LevelChanges.find(in: route([("walk", [[0, 0, 0], [5, 0, 0]])]), floors: floors).isEmpty)
    }

    func testFloorNames() {
        XCTAssertEqual(LevelChanges.floorName(1), "Ground Floor")
        XCTAssertEqual(LevelChanges.floorName(2), "First Floor")
        XCTAssertEqual(LevelChanges.floorName(4), "Third Floor")
        XCTAssertEqual(LevelChanges.floorName(30), "Floor 30")
    }

    func testBuildingFloorsDecode() throws {
        let b = try JSONDecoder().decode(Building.self, from: Data(
            #"{"key":"chavara-block","name":"Chavara Block","vps_map":"m","floors":[{"key":"chavara-block/2","name":"Floor 2","number":2,"elevation_m":4.09}]}"#.utf8))
        XCTAssertEqual(b.floors?.first?.elevationM, 4.09)
    }
}
