import Foundation

/// A poster's (or start link's) place, building and floor: `?at=<place>&b=<building>&f=<floor>`.
/// Same rules as `posterFromQr` in webxr/src/qr.ts.
public struct Poster: Equatable, Sendable {
    public var place: String?
    public var building: String?
    public var floor: Int?

    public init(place: String? = nil, building: String? = nil, floor: Int? = nil) {
        self.place = place
        self.building = building
        self.floor = floor
    }

    /// From a scanned QR text or the URL that opened the app / App Clip.
    /// Accepts a URL with `?at=`, `amala-qr:<id>`, or a bare place id.
    public init?(text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("amala-qr:") {
            guard let id = Poster.cleanId(String(t.dropFirst("amala-qr:".count))) else { return nil }
            self.init(place: id)
            return
        }
        if let comps = URLComponents(string: t), comps.scheme != nil {
            let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            let place = q["at"].flatMap(Poster.cleanId)
            let building = q["b"].flatMap(Poster.cleanId)
            let floor = q["f"].flatMap { Int($0) }
            if place == nil && building == nil && floor == nil { return nil }
            self.init(place: place, building: building, floor: floor)
            return
        }
        guard let id = Poster.cleanId(t) else { return nil }
        self.init(place: id)
    }

    public init?(url: URL) { self.init(text: url.absoluteString) }

    /// "2nd-floor-chapel" -> "2nd Floor Chapel"
    public static func placeName(_ id: String) -> String {
        id.split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    static func cleanId(_ s: String) -> String? {
        let v = s.trimmingCharacters(in: .whitespaces)
        guard v.range(of: "^[A-Za-z0-9][A-Za-z0-9-]{1,62}$", options: .regularExpression) != nil else { return nil }
        return v.lowercased()
    }
}
