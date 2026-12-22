import Foundation

// Voice route search: the visitor says a place, our own server (Shruti, on the hospital GPU
// machine) hears it, and the answer is one or more places of the map. No Apple or Google speech
// service is used. Port of webxr/src/voiceCapture.ts and voiceSearch.ts (the pure parts).

public enum VoiceLang: String, Sendable {
    case en, ml, ta
    /// The speech model for the app's language; Hindi has none yet.
    public init?(code: String) { self.init(rawValue: code) }
}

public enum VoiceClip {
    public static let targetRate = 16000
    public static let maxSeconds = 6.0
    public static let minSeconds = 0.4

    /// 16-bit PCM mono WAV.
    public static func wav(_ samples: [Float], rate: Int = targetRate) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples.count * 2)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(samples.count * 2))
        for s in samples {
            let c = max(-1, min(1, s))
            u16(UInt16(bitPattern: Int16(c < 0 ? c * 32768 : c * 32767)))
        }
        return d
    }

    public static func rms(_ s: ArraySlice<Float>) -> Float {
        guard !s.isEmpty else { return 0 }
        return (s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot()
    }

    public enum Check: Equatable, Sendable { case ok, short, quiet, clipped }

    /// Refuse clips that are too short, too quiet to hold speech, or overloaded.
    public static func check(_ samples: [Float], rate: Int = targetRate) -> Check {
        if Double(samples.count) < minSeconds * Double(rate) { return .short }
        // Loudest 100 ms window: speech near the mouth is well above -40 dBFS (0.01).
        let win = rate / 10
        var loudest: Float = 0
        var i = 0
        while i + win <= samples.count { loudest = max(loudest, rms(samples[i..<(i + win)])); i += win }
        let clipped = samples.reduce(0) { $0 + (abs($1) >= 0.999 ? 1 : 0) }
        if loudest < 0.01 { return .quiet }
        if Double(clipped) > Double(samples.count) * 0.01 { return .clipped }
        return .ok
    }
}

public struct VoiceCandidate: Decodable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let score: Double?
    /// Every place of the entry's kind (both receptions); older servers send only `id`.
    public let ids: [String]?
}

public struct VoiceAnswer: Decodable, Sendable {
    /// go / emergency (both Shruti runs agreed), choose, missing, none.
    public let action: String
    public let candidates: [VoiceCandidate]
    public let building: String?
    public let missing: String?
    public let ms: Double?

    enum CodingKeys: String, CodingKey { case action, candidates, building, missing, ms }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        action = try c.decode(String.self, forKey: .action)
        candidates = (try? c.decode([VoiceCandidate].self, forKey: .candidates)) ?? []
        building = try? c.decode(String.self, forKey: .building)
        missing = try? c.decode(String.self, forKey: .missing)
        ms = try? c.decode(Double.self, forKey: .ms)
    }
}

/// What to show for an answer.
public struct VoiceView: Equatable, Sendable {
    public var message: String
    public var cards: [VoiceCandidate]
    /// Both runs agreed on one place: start after a countdown (Cancel keeps the cards).
    public var countdown: VoiceCandidate?
    public var urgent: Bool
}

public enum Voice {
    public static let countdownSeconds = 3
    public static let maxCards = 3

    public static func view(_ a: VoiceAnswer) -> VoiceView {
        let cards = Array(a.candidates.prefix(maxCards))
        switch a.action {
        case "go", "emergency":
            if let first = cards.first, (first.ids?.count ?? 1) <= 1 {
                return VoiceView(message: "Going to \(first.name)…", cards: cards, countdown: first, urgent: a.action == "emergency")
            }
            return VoiceView(message: "Did you mean:", cards: cards, countdown: nil, urgent: false)
        case "choose":
            return VoiceView(message: "Did you mean:", cards: cards, countdown: nil, urgent: false)
        case "missing":
            return VoiceView(message: "\(a.missing ?? "That place") is not on the map yet. Please ask at the help desk.",
                             cards: [], countdown: nil, urgent: false)
        default:
            return VoiceView(message: "Sorry, I did not catch that. Tap the mic and try again, or type the name.",
                             cards: [], countdown: nil, urgent: false)
        }
    }

    public static func failureMessage(status: Int, error: String = "") -> String {
        if status == 503 && error == "busy" { return "Voice is busy right now. Please type the name." }
        if status == 503 && error == "language not ready" { return "Voice is not ready in this language yet. Please type the name." }
        return "Voice is not available. Please type the name."
    }

    public static func checkMessage(_ c: VoiceClip.Check) -> String? {
        switch c {
        case .ok: nil
        case .short: "Too short. Tap the mic and speak the place."
        case .quiet: "Too quiet. Hold the phone closer."
        case .clipped: "Too loud. Hold the phone a little further."
        }
    }
}

public struct VoicePlace: Sendable {
    public var id: String, name: String, kind: String?, building: String?
    public init(id: String, name: String, kind: String? = nil, building: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.building = building
    }
}

public final class VoiceClient: Sendable {
    public let host: URL
    let session: URLSession

    /// `host`: the server that passes /voice/query to the voice machine (the public app's address).
    public init(host: URL, session: URLSession = .shared) {
        self.host = host
        self.session = session
    }

    public func body(lang: VoiceLang, places: [VoicePlace], buildings: [(key: String, names: [String])], wav: Data) throws -> Data {
        let ps: [[String: Any]] = places.map { p in
            var o: [String: Any] = ["id": p.id, "name": p.name]
            if let k = p.kind { o["kind"] = k }
            if let b = p.building { o["building"] = b }
            return o
        }
        let body: [String: Any] = [
            "lang": lang.rawValue,
            "places": ps,
            "buildings": buildings.map { ["key": $0.key, "names": $0.names] as [String: Any] },
            "wav": wav.base64EncodedString(),
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    public enum Outcome: Sendable { case answer(VoiceAnswer), failed(String) }

    public func query(lang: VoiceLang, places: [VoicePlace], buildings: [(key: String, names: [String])], samples: [Float]) async -> Outcome {
        do {
            var req = URLRequest(url: host.appendingPathComponent("voice/query"), timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try body(lang: lang, places: places, buildings: buildings, wav: VoiceClip.wav(samples))
            let (data, res) = try await session.data(for: req)
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                let err = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String ?? ""
                return .failed(Voice.failureMessage(status: status, error: err))
            }
            return .answer(try JSONDecoder().decode(VoiceAnswer.self, from: data))
        } catch {
            return .failed(Voice.failureMessage(status: 0))
        }
    }
}
