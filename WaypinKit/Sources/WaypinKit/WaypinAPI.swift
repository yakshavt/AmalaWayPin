import Foundation

/// Which server stage the app talks to. Test first; live only on the user's go.
public enum Stage: String, Sendable {
    case test, live
    public var apiPath: String { self == .test ? "/api-test" : "/api" }
}

public struct WaypinConfig: Sendable {
    public var host: URL
    public var stage: Stage
    public var venue: String

    /// The test stack on E2E (7 Dec 2026: the waypin.* address only redirects here now; it serves the
    /// API, the localizer, voice, the voice clips and /client-log).
    public static let host = URL(string: "https://meeneko.yaksha.io")!

    /// Release builds (TestFlight, App Store) use the live server; Debug builds, run from Xcode, the test one.
    #if DEBUG
    public static let defaultStage = Stage.test
    #else
    public static let defaultStage = Stage.live
    #endif

    public static let `default` = WaypinConfig(
        host: host,
        stage: defaultStage,
        venue: "amala-ims")

    public init(host: URL, stage: Stage, venue: String) {
        self.host = host
        self.stage = stage
        self.venue = venue
    }

    /// The address of /voice/query, the voice clips and /client-log (the same host as the API since 7 Dec).
    public static let voiceHost = host

    /// POST target of the localizer gateway (same host; test stage has its own path).
    public var localizeURL: URL {
        URL(string: host.absoluteString + (stage == .test ? "/localize-test/geopose" : "/localize/geopose"))!
    }

    func url(_ path: String) -> URL {
        URL(string: host.absoluteString + stage.apiPath + "/v1/venues/" + venue + path)!
    }
}

public struct Destination: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let name: String
    public let category: String?
    public let floor: String?
    /// Building key, and the kind of place ("reception": one per building), when the server sends them.
    public let building: String?
    public let kind: String?

    /// "chavara-block/1" -> 1
    public var floorNumber: Int? { floor?.split(separator: "/").last.flatMap { Int($0) } }
}

struct DestinationsResponse: Decodable {
    let destinations: [Destination]
}

public enum WaypinError: LocalizedError {
    case http(Int)
    public var errorDescription: String? {
        switch self {
        case .http(let code): return "The navigation server answered \(code)."
        }
    }
}

public final class WaypinAPI: Sendable {
    public let config: WaypinConfig
    let session: URLSession

    public init(config: WaypinConfig = .default, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    /// POST /v1/venues/{venue}/routes; the start is in the VPS map's frame (see `Routes`).
    public func route(fromMap: Vec3d, destination: String, vpsMap: String,
                      profile: String = "default", floor: String? = nil) async throws -> Route {
        var req = URLRequest(url: config.url("/routes"), timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try Routes.requestBody(fromMap: fromMap, destination: destination, vpsMap: vpsMap,
                                              profile: profile, floor: floor)
        let (data, res) = try await session.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode != 200 { throw WaypinError.http(http.statusCode) }
        return try Routes.parse(data)
    }

    public func destinations() async throws -> [Destination] {
        var req = URLRequest(url: config.url("/destinations"), timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, res) = try await session.data(for: req)
        if let http = res as? HTTPURLResponse, http.statusCode != 200 { throw WaypinError.http(http.statusCode) }
        return try JSONDecoder().decode(DestinationsResponse.self, from: data).destinations
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
