import XCTest
@testable import WaypinKit

final class HintPolicyTests: XCTestCase {
    func testNoHintBeforeTheFirstFix() {
        XCTAssertNil(HintPolicy().next(tracked: nil))
    }

    func testHintFollowsTheTrackedPosition() throws {
        let h = try XCTUnwrap(HintPolicy().next(tracked: Vec3d(-104.9, -3.2, 1.4)))
        XCTAssertEqual(Headers.hint(h), "-104.90,-3.20,30.00,-0.20,3.00")
    }

    func testTwoFailedHintedRequestsDropTheHint() {
        var p = HintPolicy()
        p.result(ok: false, hinted: true)
        XCTAssertNotNil(p.next(tracked: Vec3d(0, 0, 1.4)))
        p.result(ok: false, hinted: true)
        XCTAssertNil(p.next(tracked: Vec3d(0, 0, 1.4)))          // search everywhere now
        p.result(ok: true, hinted: false)                          // an unhinted request worked
        XCTAssertNotNil(p.next(tracked: Vec3d(0, 0, 1.4)))
    }

    func testAFailureWithoutAHintDoesNotCount() {
        var p = HintPolicy()
        p.result(ok: false, hinted: false)
        p.result(ok: false, hinted: false)
        XCTAssertNotNil(p.next(tracked: Vec3d(0, 0, 1.4)))
    }

    func testResetStartsHintingAgain() {
        var p = HintPolicy()
        p.result(ok: false, hinted: true); p.result(ok: false, hinted: true)
        p.reset()
        XCTAssertNotNil(p.next(tracked: Vec3d(0, 0, 1.4)))
    }
}
