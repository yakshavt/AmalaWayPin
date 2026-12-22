import Foundation

// Pose maths for the iPhone app. Port of sdk/unity/.../Core/WaypinMath.cs (itself a port of
// webxr/src/vpsMath.ts), checked against the same golden values.
//
// Frames: map is right-handed with z up (the scan's world frame); the Waypin pose is
// map <- OpenCV camera (x right, y down, z forward). The "app camera" below is the
// left-handed Unity-style camera the golden values use; ARKit's camera is converted to it
// in the AR phase, not here.

public struct Vec3d: Equatable, Sendable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func - (a: Vec3d, b: Vec3d) -> Vec3d { Vec3d(a.x - b.x, a.y - b.y, a.z - b.z) }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
}

/// Unit quaternion x, y, z, w.
public struct Quatd: Equatable, Sendable {
    public var x: Double, y: Double, z: Double, w: Double
    public init(_ x: Double, _ y: Double, _ z: Double, _ w: Double) { self.x = x; self.y = y; self.z = z; self.w = w }
    public static let identity = Quatd(0, 0, 0, 1)
}

/// Pinhole intrinsics in pixels, rows top to bottom.
public struct Intrinsics: Equatable, Sendable {
    public var fx: Double, fy: Double, cx: Double, cy: Double
    public init(fx: Double, fy: Double, cx: Double, cy: Double) { self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy }

    /// The same camera for an image resized from (fromW, fromH) to (toW, toH).
    public func scaled(fromW: Int, fromH: Int, toW: Int, toH: Int) -> Intrinsics {
        let sx = Double(toW) / Double(fromW), sy = Double(toH) / Double(fromH)
        return Intrinsics(fx: fx * sx, fy: fy * sy, cx: cx * sx, cy: cy * sy)
    }
}

/// How the screen is turned relative to the camera sensor's image.
public enum ScreenRotation: Sendable { case landscapeLeft, portrait, landscapeRight, portraitUpsideDown }

/// Row-major 4x4 matrix of doubles (`m[row * 4 + col]`).
public struct Mat4d: Equatable, Sendable {
    public var m: [Double]

    public init(_ m: [Double]) {
        precondition(m.count == 16)
        self.m = m
    }

    public subscript(row: Int, col: Int) -> Double {
        get { m[row * 4 + col] }
        set { m[row * 4 + col] = newValue }
    }

    public static var identity: Mat4d { Mat4d([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]) }

    public static func * (a: Mat4d, b: Mat4d) -> Mat4d {
        var o = [Double](repeating: 0, count: 16)
        for r in 0..<4 {
            for c in 0..<4 {
                var s = 0.0
                for k in 0..<4 { s += a.m[r * 4 + k] * b.m[k * 4 + c] }
                o[r * 4 + c] = s
            }
        }
        return Mat4d(o)
    }

    /// [R t; 0 1] from a translation and a unit quaternion.
    public static func fromTranslationRotation(_ t: Vec3d, _ q: Quatd) -> Mat4d {
        let x = q.x, y = q.y, z = q.z, w = q.w
        var r = Mat4d.identity
        r[0, 0] = 1 - 2 * (y * y + z * z); r[0, 1] = 2 * (x * y - z * w);     r[0, 2] = 2 * (x * z + y * w)
        r[1, 0] = 2 * (x * y + z * w);     r[1, 1] = 1 - 2 * (x * x + z * z); r[1, 2] = 2 * (y * z - x * w)
        r[2, 0] = 2 * (x * z - y * w);     r[2, 1] = 2 * (y * z + x * w);     r[2, 2] = 1 - 2 * (x * x + y * y)
        r[0, 3] = t.x; r[1, 3] = t.y; r[2, 3] = t.z
        return r
    }

    /// Inverse of [R t; 0 1] with R orthogonal (a rotation or a reflection).
    public func inverseOrthonormal() -> Mat4d {
        var o = Mat4d.identity
        for r in 0..<3 { for c in 0..<3 { o[r, c] = self[c, r] } }
        for r in 0..<3 { o[r, 3] = -(o[r, 0] * self[0, 3] + o[r, 1] * self[1, 3] + o[r, 2] * self[2, 3]) }
        return o
    }

    public func transformPoint(_ p: Vec3d) -> Vec3d {
        Vec3d(self[0, 0] * p.x + self[0, 1] * p.y + self[0, 2] * p.z + self[0, 3],
              self[1, 0] * p.x + self[1, 1] * p.y + self[1, 2] * p.z + self[1, 3],
              self[2, 0] * p.x + self[2, 1] * p.y + self[2, 2] * p.z + self[2, 3])
    }

    public func transformDirection(_ d: Vec3d) -> Vec3d {
        Vec3d(self[0, 0] * d.x + self[0, 1] * d.y + self[0, 2] * d.z,
              self[1, 0] * d.x + self[1, 1] * d.y + self[1, 2] * d.z,
              self[2, 0] * d.x + self[2, 1] * d.y + self[2, 2] * d.z)
    }

    public var translation: Vec3d { Vec3d(self[0, 3], self[1, 3], self[2, 3]) }

    /// Unit quaternion of the rotation part (must be a proper rotation).
    public func rotation() -> Quatd {
        let m00 = self[0, 0], m01 = self[0, 1], m02 = self[0, 2]
        let m10 = self[1, 0], m11 = self[1, 1], m12 = self[1, 2]
        let m20 = self[2, 0], m21 = self[2, 1], m22 = self[2, 2]
        let tr = m00 + m11 + m22
        var s: Double
        if tr > 0 { s = (tr + 1).squareRoot() * 2; return Quatd((m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, s / 4) }
        if m00 > m11 && m00 > m22 { s = (1 + m00 - m11 - m22).squareRoot() * 2; return Quatd(s / 4, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s) }
        if m11 > m22 { s = (1 + m11 - m00 - m22).squareRoot() * 2; return Quatd((m01 + m10) / s, s / 4, (m12 + m21) / s, (m02 - m20) / s) }
        s = (1 + m22 - m00 - m11).squareRoot() * 2
        return Quatd((m02 + m20) / s, (m12 + m21) / s, s / 4, (m10 - m01) / s)
    }
}

public enum Frames {
    /// OpenCV camera of the sensor image <- app camera, for a screen orientation.
    public static func cvFromAppCamera(_ rotation: ScreenRotation) -> Mat4d {
        var m = Mat4d.identity
        switch rotation {
        case .landscapeLeft: m[1, 1] = -1
        case .landscapeRight: m[0, 0] = -1
        case .portrait: m[0, 0] = 0; m[0, 1] = -1; m[1, 0] = -1; m[1, 1] = 0
        case .portraitUpsideDown: m[0, 0] = 0; m[0, 1] = 1; m[1, 0] = 1; m[1, 1] = 0
        }
        return m
    }

    /// The rotation a frame carries once its image has been turned upright.
    public static let upright: ScreenRotation = .landscapeLeft

    /// App world <- OpenCV camera of the sent image.
    public static func appFromCv(_ appFromCamera: Mat4d, _ rotation: ScreenRotation) -> Mat4d {
        appFromCamera * cvFromAppCamera(rotation).inverseOrthonormal()
    }

    /// App world <- map, from the camera pose at capture time and the Waypin pose (map <- OpenCV camera)
    /// of the same image. Its 3x3 part is a reflection: use transformPoint / transformDirection.
    public static func appFromMap(_ appFromCamera: Mat4d, _ rotation: ScreenRotation, _ mapFromCv: Mat4d) -> Mat4d {
        appFromCv(appFromCamera, rotation) * mapFromCv.inverseOrthonormal()
    }
}

// MARK: request headers (port of Headers.cs: X-Waypin-Hint, X-Waypin-Rig, X-Map-Id)

/// Where to search, in one map's frame: centre x/y, radius (m), camera heights zmin..zmax.
public struct SearchHint: Equatable, Sendable {
    public var x: Double, y: Double, radius: Double, zMin: Double, zMax: Double
    public init(x: Double, y: Double, radius: Double, zMin: Double, zMax: Double) {
        self.x = x; self.y = y; self.radius = radius; self.zMin = zMin; self.zMax = zMax
    }
}

/// One frame of a turn: where the app camera was and how the screen was turned.
public struct TrackedCamera: Sendable {
    public var appFromCamera: Mat4d
    public var rotation: ScreenRotation
    public init(appFromCamera: Mat4d, rotation: ScreenRotation) { self.appFromCamera = appFromCamera; self.rotation = rotation }
}

public enum Headers {
    public static let maxMapCandidates = 3
    public static let maxRigFrames = 4

    private static func f(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), v) }

    /// X-Waypin-Hint for one map: "x,y,r,zmin,zmax".
    public static func hint(_ h: SearchHint) -> String {
        [h.x, h.y, h.radius, h.zMin, h.zMax].map { f($0, 2) }.joined(separator: ",")
    }

    /// X-Waypin-Hint with several candidate maps: "id=x,y,r,zmin,zmax;...".
    public static func hint(perMap: [(id: String, hint: SearchHint)]) -> String {
        perMap.map { $0.id + "=" + hint($0.hint) }.joined(separator: ";")
    }

    /// X-Map-Id: maps to try in order, at most three.
    public static func mapIds(_ ids: [String]) -> String? {
        ids.count > maxMapCandidates ? nil : ids.joined(separator: ",")
    }

    /// X-Waypin-Rig: each frame's OpenCV camera relative to the first (cam_k <- cam_0),
    /// "tx,ty,tz,qx,qy,qz,qw" per frame, ';'-separated, the first the identity.
    public static func rig(_ cameras: [TrackedCamera]) -> String? {
        guard cameras.count >= 2, cameras.count <= maxRigFrames else { return nil }
        let appFromCv0 = Frames.appFromCv(cameras[0].appFromCamera, cameras[0].rotation)
        return cameras.map { c in
            let camFromCam0 = Frames.appFromCv(c.appFromCamera, c.rotation).inverseOrthonormal() * appFromCv0
            let q = camFromCam0.rotation(), t = camFromCam0.translation
            return [t.x, t.y, t.z, q.x, q.y, q.z, q.w]
                .map { f(abs($0) < 5e-7 ? 0 : $0, 6) }.joined(separator: ",")
        }.joined(separator: ";")
    }
}
