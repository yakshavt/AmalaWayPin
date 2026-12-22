import XCTest
@testable import WaypinKit

final class LocalizerTests: XCTestCase {
    func testBodyMatchesTheWebXrShape() throws {
        let r = CameraReading(jpeg: Data([1, 2, 3]), width: 1440, height: 1920,
                              k: Intrinsics(fx: 1500, fy: 1501, cx: 720, cy: 960))
        let data = try GeoPoseRequest.body([r], requestId: "abc", timestampMs: 1234)
        let o = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(o["type"] as? String, "geopose")
        XCTAssertEqual(o["id"] as? String, "abc")
        let cams = (o["sensorReadings"] as! [String: Any])["cameraReadings"] as! [[String: Any]]
        XCTAssertEqual(cams.count, 1)
        XCTAssertEqual(cams[0]["imageFormat"] as? String, "JPG")
        XCTAssertEqual(cams[0]["size"] as? [Int], [1440, 1920])
        XCTAssertEqual(cams[0]["imageBytes"] as? String, "AQID")
        let p = cams[0]["params"] as! [String: Any]
        XCTAssertEqual(p["model"] as? String, "PINHOLE")
        XCTAssertEqual(p["modelParams"] as? [Double], [1500, 1501, 720, 960])
    }

    func testHeadersCarryCdnCopies() {
        let l = Localizer()
        let req = l.request(body: Data(), mapIds: ["amala-cloud0-aliked-v4d"], hint: nil)
        XCTAssertEqual(req.url?.path, "/localize-test/geopose")
        for p in ["X-Waypin-", "X-Meeneko-", "X-OpenVPS-"] {
            XCTAssertEqual(req.value(forHTTPHeaderField: p + "Map"), "amala-cloud0-aliked-v4d")
            XCTAssertEqual(req.value(forHTTPHeaderField: p + "Refine-Intrinsics"), "false")
            XCTAssertNil(req.value(forHTTPHeaderField: p + "Hint"))
        }
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/vnd.oscp+json;version=2.0")
        XCTAssertNil(req.value(forHTTPHeaderField: "X-API-Key"))
    }

    func testParseAnswer() {
        let json = #"{"poses":[{"pose":{"t":{"x":-84.2,"y":-4.1,"z":5.3},"q":{"x":0,"y":0,"z":0,"w":1}}}],"map_id":"m1","inliers":412}"#
        let r = Localizer.parse(Data(json.utf8), status: 200, into: LocalizeResult())
        XCTAssertTrue(r.ok)
        XCTAssertEqual(r.mapId, "m1")
        XCTAssertEqual(r.inliers, 412)
        XCTAssertEqual(r.position, Vec3d(-84.2, -4.1, 5.3))
    }

    func testParseFailureKeepsServerMessage() {
        let r = Localizer.parse(Data(#"{"ERROR":"no match"}"#.utf8), status: 404, into: LocalizeResult())
        XCTAssertFalse(r.ok)
        XCTAssertEqual(r.error, "no match")
        XCTAssertEqual(Localizer.parse(Data(), status: 503, into: LocalizeResult()).error, "HTTP 503")
    }

    func testUprightTurnForPortrait() {
        let k = Intrinsics(fx: 1500, fy: 1510, cx: 960, cy: 720)   // 1920 x 1440 sensor image
        let u = UprightImage.turn(k, w: 1920, h: 1440, .portrait)
        XCTAssertEqual(u, Intrinsics(fx: 1510, fy: 1500, cx: 720, cy: 960))
        XCTAssertEqual(UprightImage.size(w: 1920, h: 1440, .portrait).width, 1440)
        XCTAssertEqual(UprightImage.turn(k, w: 1920, h: 1440, .landscapeLeft), k)
    }

    func testBuildingsAndPlacesDecode() throws {
        let b = try JSONDecoder().decode(BuildingsResponse.self, from: Data(
            #"{"buildings":[{"key":"chavara-block","name":"Chavara Block","vps_map":"amala-cloud0-aliked-v4d","origin":{}}]}"#.utf8))
        XCTAssertEqual(b.buildings[0].vpsMap, "amala-cloud0-aliked-v4d")
        let p = try JSONDecoder().decode(PlacesResponse.self, from: Data(
            #"{"places":[{"id":"cafe","name":"Cafe","category":"food","floor":1,"x":-140,"y":0,"z":0}]}"#.utf8))
        XCTAssertEqual(p.places[0].name, "Cafe")
    }

    func testNearestPlaceStaysOnTheCamerasFloor() {
        let places = [
            Place(id: "a", name: "Lobby", category: "area", floor: 1, x: 0, y: 0, z: 0),
            Place(id: "b", name: "Chapel Up", category: "area", floor: 2, x: 1, y: 0, z: 4.1),
            Place(id: "l", name: "Lift", category: "lift", floor: 1, x: 0.1, y: 0, z: 0),
        ]
        XCTAssertEqual(Venue.nearest(to: Vec3d(2, 0, 1.4), in: places)?.id, "a")      // floor 1, lift ignored
        XCTAssertEqual(Venue.nearest(to: Vec3d(2, 0, 5.5), in: places)?.id, "b")      // floor 2
        XCTAssertNil(Venue.nearest(to: Vec3d(0, 0, 1.4), in: []))
    }
}
