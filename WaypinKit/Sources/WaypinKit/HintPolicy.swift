import Foundation

/// Where the localizer should search (X-Waypin-Hint: a circle and a height band in the map's frame),
/// once the visitor has been found and ARKit tracks them. Port of the idea in webxr/src/hint.ts:
/// the search follows the tracked position (radius 30 m) and the camera heights of the floor they are
/// on, so a look-alike corridor on another floor, or far away, cannot answer. A wrong hint forces a
/// wrong answer, so after two failed hinted requests in a row the hint is dropped until a request
/// succeeds again.
public struct HintPolicy: Sendable {
    /// Search radius (m) around the tracked position.
    public static let trackingRadius = 30.0
    /// Hinted requests that may fail in a row before the hint is dropped.
    public static let maxFailures = 2
    /// The height band is the camera height now, this far (m) either way: tracking drifts a little, and
    /// on a staircase the visitor climbs while a request is on its way.
    public static let band = 1.6

    private var failures = 0

    public init() {}

    /// The hint for the next request, or nil (search everywhere) before the first fix, while tracking is
    /// in doubt, or after repeated failures.
    public func next(tracked: Vec3d?) -> SearchHint? {
        guard let tracked, failures < Self.maxFailures else { return nil }
        return SearchHint(x: tracked.x, y: tracked.y, radius: Self.trackingRadius,
                          zMin: tracked.z - Self.band, zMax: tracked.z + Self.band)
    }

    /// The outcome of a request that was sent with a hint (`hinted`) or without.
    public mutating func result(ok: Bool, hinted: Bool) {
        if ok { failures = 0 } else if hinted { failures += 1 }
    }

    /// A new alignment started (tracking was in doubt): hint again from the next request.
    public mutating func reset() { failures = 0 }
}
