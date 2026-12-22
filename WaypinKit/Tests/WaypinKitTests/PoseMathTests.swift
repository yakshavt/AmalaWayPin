import XCTest
@testable import WaypinKit

/// Checked against sdk/unity/tests/golden/golden.json (made from the WebXR app's vpsMath.ts).
final class PoseMathTests: XCTestCase {
    private var golden: [String: Any]!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "golden", withExtension: "json"))
        golden = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    }

    private func pose(_ p: [String: Any]) -> Mat4d {
        let t = p["t"] as! [String: Double], q = p["q"] as! [String: Double]
        return .fromTranslationRotation(Vec3d(t["x"]!, t["y"]!, t["z"]!), Quatd(q["x"]!, q["y"]!, q["z"]!, q["w"]!))
    }

    private var cams: [Mat4d] { (golden["unityCams"] as! [[String: Any]]).map(pose) }
    private var mapFromCv: Mat4d { pose(golden["mapFromCv"] as! [String: Any]) }

    func testAppFromMapMatchesWebXr() {
        let m = Frames.appFromMap(cams[0], .landscapeLeft, mapFromCv)
        let want = golden["unityFromMapRowMajor"] as! [Double]
        for i in 0..<16 { XCTAssertEqual(m.m[i], want[i], accuracy: 1e-9, "element \(i)") }
    }

    func testRigHeaderMatchesWebXr() {
        let tracked = cams.map { TrackedCamera(appFromCamera: $0, rotation: .landscapeLeft) }
        XCTAssertEqual(Headers.rig(tracked), golden["rigHeader"] as? String)
    }

    func testHintHeaderMatchesWebXr() {
        let h = SearchHint(x: -84.79, y: -4.44, radius: 15, zMin: 4.2, zMax: 6.5)
        XCTAssertEqual(Headers.hint(h), golden["hint"] as? String)
    }

    func testRigNeedsTwoToFourFrames() {
        let c = TrackedCamera(appFromCamera: cams[0], rotation: .landscapeLeft)
        XCTAssertNil(Headers.rig([c]))
        XCTAssertNil(Headers.rig(Array(repeating: c, count: 5)))
        XCTAssertNil(Headers.mapIds(["a", "b", "c", "d"]))
        XCTAssertEqual(Headers.mapIds(["a", "b"]), "a,b")
    }

    /// In every screen orientation a map point lands on the same pixel whether projected with the
    /// Waypin pose or carried into the app frame and projected through the app camera.
    func testMapPointsProjectToSamePixel() {
        let k = Intrinsics(fx: 480.2, fy: 479.8, cx: 321.5, cy: 238.9)
        for rot in [ScreenRotation.landscapeLeft, .portrait, .landscapeRight, .portraitUpsideDown] {
            let appFromMap = Frames.appFromMap(cams[1], rot, mapFromCv)
            let p = mapFromCv.transformPoint(Vec3d(0.4, -0.3, 3.0))
            let direct = mapFromCv.inverseOrthonormal().transformPoint(p)
            let via = Frames.cvFromAppCamera(rot).transformPoint(
                cams[1].inverseOrthonormal().transformPoint(appFromMap.transformPoint(p)))
            XCTAssertEqual(k.fx * direct.x / direct.z + k.cx, k.fx * via.x / via.z + k.cx, accuracy: 1e-9)
            XCTAssertEqual(k.fy * direct.y / direct.z + k.cy, k.fy * via.y / via.z + k.cy, accuracy: 1e-9)
        }
    }

    func testQuaternionRoundTrip() {
        let q = Quatd(0.5368072466256021, -0.26840362331280104, 0.6262751210632024, 0.49757104789172696)
        let r = Mat4d.fromTranslationRotation(Vec3d(0, 0, 0), q).rotation()
        XCTAssertEqual(r.x, q.x, accuracy: 1e-12); XCTAssertEqual(r.w, q.w, accuracy: 1e-12)
    }

    func testIntrinsicsScale() {
        let k = Intrinsics(fx: 1000, fy: 1000, cx: 500, cy: 250).scaled(fromW: 1000, fromH: 500, toW: 500, toH: 250)
        XCTAssertEqual(k, Intrinsics(fx: 500, fy: 500, cx: 250, cy: 125))
    }
}
