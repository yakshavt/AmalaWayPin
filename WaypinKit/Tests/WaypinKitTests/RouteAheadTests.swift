import XCTest
@testable import WaypinKit

final class RouteAheadTests: XCTestCase {
    private let line: [SIMD2<Double>] = [[0, 0], [10, 0], [10, 10]]

    func testThreeMetresAhead() {
        XCTAssertEqual(RouteAhead.point(on: line, from: [5, 1], metres: 3), [8, 0])
    }

    func testAroundTheCorner() {
        XCTAssertEqual(RouteAhead.point(on: line, from: [5, 1], metres: 7), [10, 2])
    }

    /// The bug seen on the stairs: route points behind the visitor must never be the target.
    func testNeverPointsBackAtThePastRoute() {
        let p = RouteAhead.point(on: line, from: [8, 0], metres: 3)!
        XCTAssertGreaterThan(p.x, 8)
        let walkedFar = RouteAhead.point(on: line, from: [10, 6], metres: 3)!
        XCTAssertEqual(walkedFar, [10, 9])
    }

    func testPastTheEnd() {
        XCTAssertEqual(RouteAhead.point(on: line, from: [10, 9.5], metres: 3), [10, 10])
        XCTAssertNil(RouteAhead.point(on: [], from: [0, 0], metres: 3))
    }
}
