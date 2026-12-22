import XCTest
import simd
@testable import WaypinKit

final class SteadyGateTests: XCTestCase {
    private func dir(_ deg: Double) -> SIMD3<Float> { SIMD3(Float(sin(deg * .pi / 180)), 0, Float(-cos(deg * .pi / 180))) }

    func testSteadyAfterTheHoldTime() {
        var g = SteadyGate()
        XCTAssertFalse(g.update(time: 0, forward: dir(0)))      // nothing to compare with yet
        XCTAssertFalse(g.update(time: 0.1, forward: dir(0)))    // steady, but not for 0.2 s yet
        XCTAssertTrue(g.update(time: 0.3, forward: dir(0)))
    }

    func testTurningFastIsNotSteadyAndRestartsTheClock() {
        var g = SteadyGate()
        _ = g.update(time: 0, forward: dir(0))
        _ = g.update(time: 0.1, forward: dir(0))
        XCTAssertTrue(g.update(time: 0.3, forward: dir(0)))
        XCTAssertFalse(g.update(time: 0.4, forward: dir(20)))   // 200 degrees per second
        XCTAssertFalse(g.update(time: 0.5, forward: dir(20)))   // steady again, clock restarted
        XCTAssertTrue(g.update(time: 0.7, forward: dir(20)))
    }

    func testSlowTurnIsFine() {
        var g = SteadyGate()
        var ok = false
        for i in 0...10 { ok = g.update(time: Double(i) * 0.1, forward: dir(Double(i) * 2)) }   // 20 degrees per second
        XCTAssertTrue(ok)
    }

    func testAGapInFramesStartsAgain() {
        var g = SteadyGate()
        _ = g.update(time: 0, forward: dir(0))
        XCTAssertFalse(g.update(time: 2, forward: dir(0)))      // 2 s without frames: do not trust the old reading
    }
}
