import XCTest
@testable import WaypinKit

/// Same cases as sdk/unity/tests (CoreTests.Judge_*, NavTests.Route_*, Lobby_to_cafeteria_*).
final class RoutesFixTests: XCTestCase {
    func testJudgeHoldsLookalikeJumpUntilThreeAgree() {
        let east = Vec3d(-30, -6, 3.0), lobby = Vec3d(-152.6, 5.3, 3.5)
        XCTAssertEqual(FixJudge.judge(fix: east, tracked: nil, candidateTracked: nil), .first)
        XCTAssertEqual(FixJudge.judge(fix: Vec3d(-31, -5.5, 3.2), tracked: east, candidateTracked: nil), .consistent)
        XCTAssertEqual(FixJudge.judge(fix: lobby, tracked: east, candidateTracked: nil), .held)
        XCTAssertEqual(FixJudge.judge(fix: Vec3d(-152, 5, 3.4), tracked: east, candidateTracked: lobby), .agreeing)
        XCTAssertEqual(FixJudge.judge(fix: Vec3d(-152, 5, 3.4), tracked: east, candidateTracked: lobby, agreed: 1), .confirmedJump)
        XCTAssertEqual(FixJudge.judge(fix: Vec3d(-30, -6, 6.2), tracked: Vec3d(-30, -6, 1.5), candidateTracked: nil), .held)
        let floorOf: (Double) -> Int = { $0 >= 3.5 ? 2 : 1 }
        XCTAssertEqual(FixJudge.judge(fix: Vec3d(-95.9, 20.4, 1.4), tracked: nil, candidateTracked: nil,
                                      floorOf: floorOf, chosenFloor: 2), .offFloor)
        XCTAssertTrue(FixJudge.applies(.first)); XCTAssertFalse(FixJudge.applies(.held))
    }

    func testJumpLimitGrowsWithWalkedDistance() {
        XCTAssertEqual(FixJudge.jumpLimit(walked: nil), 5)
        XCTAssertEqual(FixJudge.jumpLimit(walked: 0), 1.5)
        XCTAssertEqual(FixJudge.jumpLimit(walked: 10), 3.0, accuracy: 1e-12)
        XCTAssertEqual(FixJudge.jumpLimit(walked: 100), 5)
    }

    func testRouteBodyAndAnswer() throws {
        let body = try JSONSerialization.jsonObject(with: Routes.requestBody(
            fromMap: Vec3d(-156.9, 5.8, -0.4), destination: "blood-centre", vpsMap: "amala-cloud0-v2c")) as! [String: Any]
        let from = body["from"] as! [String: Any]
        XCTAssertEqual((from["map"] as! [Double])[0], -156.9)
        XCTAssertNil(from["floor"])
        XCTAssertEqual((body["to"] as! [String: String])["destination"], "blood-centre")
        XCTAssertEqual(body["vps_map"] as? String, "amala-cloud0-v2c")
        XCTAssertEqual(body["profile"] as? String, "default")

        let json = #"""
        {"profile":"default","from_floor":"amala/1","vps_map":"m",
         "destination":{"key":"blood-centre","name":"Blood Centre"},"total_m":31.5,"level_changes":1,
         "legs":[{"kind":"walk","length_m":10,"map":[[0,0,0],[10,0,0]]},
                 {"kind":"lift","length_m":4.1,"map":[[10,0,0],[10,0,4.1]]},
                 {"kind":"walk","length_m":17.4,"map":[[10,0,4.1],[10,17.4,4.1]]}]}
        """#
        let route = try Routes.parse(Data(json.utf8))
        XCTAssertEqual(route.destinationName, "Blood Centre")
        XCTAssertEqual(route.fromFloor, "amala/1")
        XCTAssertEqual(route.levelChanges, 1)
        XCTAssertTrue(route.legs[1].changesLevel)
        XCTAssertEqual(route.points().count, 4)
        XCTAssertEqual(route.points()[3].z, 4.1)

        let dots = Routes.along(route.legs[0].map, spacing: 2.5)
        XCTAssertEqual(dots.map(\.point.x), [0, 2.5, 5, 7.5, 10])
        XCTAssertTrue(dots.allSatisfy { $0.headingDeg == 0 })

        XCTAssertThrowsError(try Routes.parse(Data(#"{"destination":{},"legs":[{"kind":"walk","campus":[[0,0]]}]}"#.utf8)))
    }

    func testLobbyToCafeteriaReadsAsArrows() throws {
        // POST /api-test/v1/venues/amala-ims/routes on 17 Nov (R28, aliked-v4c); 36.3 m, ahead 7 m then left along the corridor.
        let json = #"""
        {"profile":"default","from_floor":"chavara-block/1","vps_map":"amala-cloud0-aliked-v4c",
         "destination":{"key":"amala-poi-9114137c","name":"Cafeteria"},"total_m":36.26,"level_changes":0,"legs":[
          {"kind":"walk","length_m":0.62,"map":[[-157.247,4.69,0.039],[-156.981,5.249,0.04]]},
          {"kind":"walk","length_m":2.07,"map":[[-156.981,5.249,0.04],[-156.926,3.183,0.038]]},
          {"kind":"walk","length_m":5.28,"map":[[-156.926,3.183,0.038],[-154.241,-1.368,0.016]]},
          {"kind":"walk","length_m":3.51,"map":[[-154.241,-1.368,0.016],[-151.456,-3.503,-0.003]]},
          {"kind":"walk","length_m":24.77,"map":[[-151.456,-3.503,-0.003],[-138.574,-3.504,-0.021],[-126.678,-3.473,-0.026]]}]}
        """#
        let route = try Routes.parse(Data(json.utf8))
        XCTAssertEqual(route.destinationName, "Cafeteria")
        XCTAssertEqual(route.fromFloor, "chavara-block/1")
        let line = route.points()
        XCTAssertEqual(line.last, Vec3d(-126.678, -3.473, -0.026))
        let arrows = Routes.along(line, spacing: 1.0)
        XCTAssertTrue((36...38).contains(arrows.count), "\(arrows.count)")
        XCTAssertTrue(arrows.suffix(20).allSatisfy { abs($0.headingDeg) <= 2 })
    }
}
