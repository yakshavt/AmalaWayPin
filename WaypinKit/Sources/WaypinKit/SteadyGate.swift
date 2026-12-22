import Foundation
import simd

/// Says when the camera is steady enough to send a photo. A photo taken while the phone is turning
/// is blurred, and the localizer answers "could not localize" (404) after a 3 s round trip: in the
/// 30 Nov tests the first one or two requests of each stage failed this way. Walking is fine, so
/// only the turning of the view counts, not the phone's speed.
public struct SteadyGate: Sendable {
    /// The view may turn at most this fast (degrees per second)...
    public var maxTurnDegPerSecond = 35.0
    /// ...for at least this long (seconds).
    public var holdSeconds = 0.2

    private var last: (time: Double, forward: SIMD3<Float>)?
    private var steadySince: Double?

    public init() {}

    /// Call with every ARKit frame. `forward` is where the camera looks.
    public mutating func update(time: Double, forward: SIMD3<Float>) -> Bool {
        defer { last = (time, forward) }
        guard let last, time - last.time > 0, time - last.time < 0.5 else {
            steadySince = time          // the first frame, or one after a gap: start counting from here
            return false
        }
        let dot = max(-1, min(1, simd_dot(simd_normalize(last.forward), simd_normalize(forward))))
        let turn = Double(acos(dot)) * 180 / .pi / (time - last.time)
        guard turn <= maxTurnDegPerSecond else { steadySince = nil; return false }
        if steadySince == nil { steadySince = time }
        return time - (steadySince ?? time) >= holdSeconds - 1e-6
    }
}
