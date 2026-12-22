import XCTest
@testable import WaypinKit

final class ArAlignTests: XCTestCase {
    /// A portrait phone held level at 1.4 m, looking along map +x (map z up). The localizer's pose
    /// for the upright image: camera right = map -y, down = map -z, forward = map +x.
    private var mapFromCv: Mat4d {
        Mat4d([0, 0, 1, 10,
               -1, 0, 0, 5,
               0, -1, 0, 1.4,
               0, 0, 0, 1])
    }

    /// ARKit's camera for the same pose, world origin at the phone, looking along world -z:
    /// camera x (image right in landscape = down in portrait) = world -y, camera y = world +x,
    /// camera z (towards the viewer) = world +z.
    private var arFromCamera: Mat4d {
        Mat4d([0, 1, 0, 0,
               -1, 0, 0, 1.4,
               0, 0, 1, 0,
               0, 0, 0, 1])
    }

    func testPointAheadLandsAheadInTheArWorld() {
        let m = ArAlign.arFromMap(arFromCamera: arFromCamera, mapFromCv: mapFromCv)
        let ahead = m.transformPoint(Vec3d(15, 5, 1.4))      // 5 m ahead of the camera, camera height
        XCTAssertEqual(ahead.x, 0, accuracy: 1e-9)
        XCTAssertEqual(ahead.y, 1.4, accuracy: 1e-9)
        XCTAssertEqual(ahead.z, -5, accuracy: 1e-9)
        let floor = m.transformPoint(Vec3d(10, 5, 0))        // the floor under the phone
        XCTAssertEqual(floor.x, 0, accuracy: 1e-9)
        XCTAssertEqual(floor.y, 0, accuracy: 1e-9)
        XCTAssertEqual(floor.z, 0, accuracy: 1e-9)
    }

    func testRightOfTheCameraStaysRight() {
        let m = ArAlign.arFromMap(arFromCamera: arFromCamera, mapFromCv: mapFromCv)
        let right = m.transformPoint(Vec3d(10, 4, 1.4))      // 1 m to the right (map -y)
        XCTAssertEqual(right.x, 1, accuracy: 1e-9)            // ARKit world +x is right when facing -z
    }

    func testAlignmentIsARotation() {
        let m = ArAlign.arFromMap(arFromCamera: arFromCamera, mapFromCv: mapFromCv)
        let det = m[0, 0] * (m[1, 1] * m[2, 2] - m[1, 2] * m[2, 1])
            - m[0, 1] * (m[1, 0] * m[2, 2] - m[1, 2] * m[2, 0])
            + m[0, 2] * (m[1, 0] * m[2, 1] - m[1, 1] * m[2, 0])
        XCTAssertEqual(det, 1, accuracy: 1e-9)               // no mirror image
    }

    func testAverageOfNoisyFixes() {
        // the same alignment seen three times with +-0.3 m and +-2 degrees of yaw noise
        func align(dx: Double, yawDeg: Double) -> Mat4d {
            let h = yawDeg * .pi / 360
            return Mat4d.fromTranslationRotation(Vec3d(5 + dx, 2, 0), Quatd(0, sin(h), 0, cos(h)))
        }
        let avg = ArAlign.average([align(dx: 0.3, yawDeg: 2), align(dx: -0.3, yawDeg: -2), align(dx: 0, yawDeg: 0)])!
        XCTAssertEqual(avg.translation.x, 5, accuracy: 1e-9)
        let q = avg.rotation()
        XCTAssertEqual(q.y, 0, accuracy: 1e-6)             // yaw noise cancels
        XCTAssertEqual(q.w, 1, accuracy: 1e-6)
        XCTAssertEqual(ArAlign.average([align(dx: 0, yawDeg: 10)])?.translation.x, 5)
        XCTAssertNil(ArAlign.average([]))
    }

    func testAverageIgnoresQuaternionSign() {
        let q = Quatd(0, 0.5, 0, (0.75).squareRoot())
        let a = Mat4d.fromTranslationRotation(Vec3d(0, 0, 0), q)
        let b = Mat4d.fromTranslationRotation(Vec3d(0, 0, 0), Quatd(-q.x, -q.y, -q.z, -q.w))   // same rotation
        let avg = ArAlign.average([a, b])!
        XCTAssertEqual(avg[0, 0], a[0, 0], accuracy: 1e-9)
    }

    func testRoundTripToMap() {
        let m = ArAlign.arFromMap(arFromCamera: arFromCamera, mapFromCv: mapFromCv)
        let back = ArAlign.mapPoint(m.transformPoint(Vec3d(-80, 12.5, 4)), arFromMap: m)
        XCTAssertEqual(back.x, -80, accuracy: 1e-9)
        XCTAssertEqual(back.y, 12.5, accuracy: 1e-9)
        XCTAssertEqual(back.z, 4, accuracy: 1e-9)
    }
}
