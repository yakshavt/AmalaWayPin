import XCTest
@testable import WaypinKit

final class PosterTests: XCTestCase {
    func testPosterURL() {
        let p = Poster(text: "https://waypin.immersiveskillsacademy.com/go/?at=Room-234-Pillar-Tag&b=st-marys&f=2")
        XCTAssertEqual(p, Poster(place: "room-234-pillar-tag", building: "st-marys", floor: 2))
    }

    func testFloorMustBeInteger() {
        XCTAssertEqual(Poster(text: "https://x.test/?at=lab&f=1.5")?.floor, nil)
    }

    func testAmalaQrAndBareId() {
        XCTAssertEqual(Poster(text: "amala-qr:Reception")?.place, "reception")
        XCTAssertEqual(Poster(text: "reception")?.place, "reception")
        XCTAssertNil(Poster(text: "not a poster!"))
        XCTAssertNil(Poster(text: "https://x.test/"))
    }

    func testPlaceName() {
        XCTAssertEqual(Poster.placeName("2nd-floor-chapel"), "2nd Floor Chapel")
    }

    func testDestinationsDecode() throws {
        let json = #"{"destinations":[{"id":"c4","key":"amala-poi-1","name":"Aabba Counter","labels":{},"category":"department","floor":"chavara-block/1"}]}"#
        let d = try JSONDecoder().decode(DestinationsResponse.self, from: Data(json.utf8)).destinations[0]
        XCTAssertEqual(d.name, "Aabba Counter")
        XCTAssertEqual(d.floorNumber, 1)
    }
}
