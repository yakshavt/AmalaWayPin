import Foundation

// Whether to trust a new fix. Port of FixJudge.cs (judgeFix / jumpLimit in webxr/src/vpsMath.ts):
// look-alike places (the same corridor 14-18 m along, the floor below) must not move the map on one fix.

public enum FixVerdict: Sendable { case first, consistent, confirmedJump, agreeing, held, offFloor }

public enum FixJudge {
    /// Agreeing fixes in a row (the held one included) needed to move the map.
    public static let jumpFixes = 3
    public static let smallJumpM = 1.5, driftAllowPerM = 0.15, maxJumpM = 5.0

    /// How far (m) a fix may differ from tracking and be used at once, `walked` m after the last applied fix.
    public static func jumpLimit(walked: Double?) -> Double {
        guard let w = walked else { return maxJumpM }
        return min(maxJumpM, smallJumpM + driftAllowPerM * w)
    }

    /// - fix: camera position of the new fix (map frame).
    /// - tracked: where tracking under the current alignment puts the camera at capture time (nil before the first fix).
    /// - candidateTracked: the same under a held, unconfirmed alignment (nil if none).
    /// - floorOf: floor of a camera height; nil skips the floor check.
    /// - chosenFloor: floor the user picked (nil: auto).
    /// - agreed: fixes after the held one that already agreed with it.
    public static func judge(fix: Vec3d, tracked: Vec3d?, candidateTracked: Vec3d?,
                             floorOf: ((Double) -> Int)? = nil, chosenFloor: Int? = nil, agreed: Int = 0,
                             needed: Int = jumpFixes, maxJump: Double = 5, agree: Double = 3) -> FixVerdict {
        if let floorOf, let f = chosenFloor, floorOf(fix.z) != f { return .offFloor }
        guard let t = tracked else { return .first }
        func near(_ p: Vec3d, _ limit: Double, _ dz: Double) -> Bool {
            ((p.x - fix.x) * (p.x - fix.x) + (p.y - fix.y) * (p.y - fix.y)).squareRoot() <= limit && abs(p.z - fix.z) <= dz
        }
        if near(t, maxJump, 2.0) { return .consistent }
        if let c = candidateTracked, near(c, agree, 1.5) {
            return agreed + 2 >= needed ? .confirmedJump : .agreeing
        }
        return .held
    }

    public static func applies(_ v: FixVerdict) -> Bool {
        v == .first || v == .consistent || v == .confirmedJump
    }
}
