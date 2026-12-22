import Foundation

public enum RouteAhead {
    /// The point `metres` further along a route line than the place on it nearest to `p`.
    /// Everything is in one flat plane (the caller picks the two floor axes). Parts of the route
    /// the visitor has already walked are never chosen. Past the end, the last point.
    public static func point(on line: [SIMD2<Double>], from p: SIMD2<Double>, metres: Double) -> SIMD2<Double>? {
        guard let last = line.last else { return nil }
        guard line.count > 1 else { return last }
        // nearest place on the line: segment index and the projected point
        var bestSeg = 0
        var bestPoint = line[0]
        var bestDist = Double.infinity
        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let ab = b - a
            let len2 = ab.x * ab.x + ab.y * ab.y
            let t = len2 < 1e-12 ? 0 : min(1, max(0, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / len2))
            let q = a + ab * t
            let d = ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot()
            if d < bestDist { bestDist = d; bestSeg = i; bestPoint = q }
        }
        // walk forward from there
        var remaining = metres
        var from = bestPoint
        for i in (bestSeg + 1)..<line.count {
            let to = line[i]
            let d = to - from
            let len = (d.x * d.x + d.y * d.y).squareRoot()
            if len >= remaining, len > 1e-9 { return from + d * (remaining / len) }
            remaining -= len
            from = to
        }
        return last
    }
}
