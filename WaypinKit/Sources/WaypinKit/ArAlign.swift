import Foundation

// ARKit world <- map. A localizer fix gives map <- OpenCV camera of the upright (portrait) image
// that was sent; ARKit gave the camera pose at the moment of capture. Together they place the
// route (map frame, right-handed, z up) in ARKit's world (right-handed, y up).
//
// ARKit's camera follows the captured image, which is landscape with the home button on the right:
// x = image right, y = image up, z = towards the viewer. The image we send is turned 90 degrees
// clockwise into portrait (UprightImage, `.portrait`), so its OpenCV axes are
//   right = ARKit y,  down = ARKit x,  forward = -ARKit z.
public enum ArAlign {
    /// OpenCV camera of the upright (portrait) image <- ARKit camera (a proper rotation).
    public static let uprightCvFromArCamera = Mat4d([0, 1, 0, 0,
                                                     1, 0, 0, 0,
                                                     0, 0, -1, 0,
                                                     0, 0, 0, 1])

    /// ARKit world <- map.
    public static func arFromMap(arFromCamera: Mat4d, mapFromCv: Mat4d) -> Mat4d {
        let arFromCv = arFromCamera * uprightCvFromArCamera.inverseOrthonormal()
        return arFromCv * mapFromCv.inverseOrthonormal()
    }

    /// The mean of several alignments from successive fixes (ARKit's world holds still over a few
    /// seconds, so each fix is a noisy look at the same transform): mean translation, and the
    /// mean rotation as a normalised sum of quaternions with their signs aligned.
    public static func average(_ list: [Mat4d]) -> Mat4d? {
        guard let first = list.first else { return nil }
        if list.count == 1 { return first }
        var t = Vec3d(0, 0, 0)
        var q = (x: 0.0, y: 0.0, z: 0.0, w: 0.0)
        let ref = first.rotation()
        for m in list {
            let tr = m.translation
            t = Vec3d(t.x + tr.x, t.y + tr.y, t.z + tr.z)
            var r = m.rotation()
            if r.x * ref.x + r.y * ref.y + r.z * ref.z + r.w * ref.w < 0 { r = Quatd(-r.x, -r.y, -r.z, -r.w) }
            q = (q.x + r.x, q.y + r.y, q.z + r.z, q.w + r.w)
        }
        let n = Double(list.count)
        let len = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).squareRoot()
        return Mat4d.fromTranslationRotation(Vec3d(t.x / n, t.y / n, t.z / n),
                                             Quatd(q.x / len, q.y / len, q.z / len, q.w / len))
    }

    /// A point of ARKit's world in the map frame.
    public static func mapPoint(_ arPoint: Vec3d, arFromMap: Mat4d) -> Vec3d {
        arFromMap.inverseOrthonormal().transformPoint(arPoint)
    }
}
