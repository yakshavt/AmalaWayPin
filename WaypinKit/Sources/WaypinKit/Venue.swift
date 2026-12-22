import Foundation

// Buildings (with the VPS map each is localized in) and places in a map's frame.

public struct Building: Decodable, Identifiable, Hashable, Sendable {
    public let key: String
    public let name: String
    public let vpsMap: String?
    public let floors: [FloorInfo]?
    public var id: String { key }

    enum CodingKeys: String, CodingKey { case key, name, floors, vpsMap = "vps_map" }
}

struct BuildingsResponse: Decodable { let buildings: [Building] }

/// A destination (or a lift/stairs entry) in the map frame.
public struct Place: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let category: String?
    /// Floor level index as the server numbers them.
    public let floor: Int?
    public let x: Double, y: Double, z: Double

    public var isConnector: Bool { category == "lift" || category == "stairs" }
    public var map: Vec3d { Vec3d(x, y, z) }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? id
        category = try? c.decode(String.self, forKey: .category)
        floor = try? c.decode(Int.self, forKey: .floor)
        x = (try? c.decode(Double.self, forKey: .x)) ?? 0
        y = (try? c.decode(Double.self, forKey: .y)) ?? 0
        z = (try? c.decode(Double.self, forKey: .z)) ?? 0
    }
    enum K: String, CodingKey { case id, name, category, floor, x, y, z }

    public init(id: String, name: String, category: String? = nil, floor: Int? = nil, x: Double, y: Double, z: Double) {
        self.id = id; self.name = name; self.category = category; self.floor = floor; self.x = x; self.y = y; self.z = z
    }
}

struct PlacesResponse: Decodable { let places: [Place] }

public enum Venue {
    /// The place a camera position (map frame, z up) is nearest to, on the camera's own floor.
    /// The camera is `Routes.phoneHeight` above the floor; a height difference counts three times
    /// as much as distance along the floor so a place one floor away is not picked.
    public static func nearest(to camera: Vec3d, in places: [Place]) -> Place? {
        let floorZ = camera.z - Routes.phoneHeight
        return places.filter { !$0.isConnector && $0.floor != nil }.min { a, b in
            score(a, camera, floorZ) < score(b, camera, floorZ)
        }
    }

    private static func score(_ p: Place, _ cam: Vec3d, _ floorZ: Double) -> Double {
        let d = ((p.x - cam.x) * (p.x - cam.x) + (p.y - cam.y) * (p.y - cam.y)).squareRoot()
        return d + 3 * abs(p.z - floorZ)
    }
}

extension WaypinAPI {
    func getJSON(_ path: String) async throws -> Data {
        var req = URLRequest(url: config.url(path), timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, res) = try await session.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode != 200 { throw WaypinError.http(http.statusCode) }
        return data
    }

    /// GET /v1/venues/{venue}/buildings
    public func buildings() async throws -> [Building] {
        try JSONDecoder().decode(BuildingsResponse.self, from: await getJSON("/buildings")).buildings
    }

    /// Places of the live release in one map's frame: GET /v1/venues/{venue}/map-graph?vps_map=
    public func places(vpsMap: String) async throws -> [Place] {
        let q = vpsMap.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? vpsMap
        return try JSONDecoder().decode(PlacesResponse.self, from: await getJSON("/map-graph?vps_map=" + q)).places
    }
}
