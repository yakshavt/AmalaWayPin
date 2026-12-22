import XCTest
@testable import WaypinKit

final class VoiceTests: XCTestCase {
    func testWavHeaderAndSize() {
        let w = VoiceClip.wav([0, 0.5, -0.5], rate: 16000)
        XCTAssertEqual(w.count, 44 + 6)
        XCTAssertEqual(String(decoding: w[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: w[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(w.subdata(in: 24..<28), Data([0x80, 0x3E, 0, 0]))     // 16000 Hz
        XCTAssertEqual(w.subdata(in: 46..<48), Data([0xFF, 0x3F]))           // 0.5 * 32767 = 16383
    }

    func testClipChecks() {
        let rate = VoiceClip.targetRate
        XCTAssertEqual(VoiceClip.check([Float](repeating: 0.1, count: 100), rate: rate), .short)
        XCTAssertEqual(VoiceClip.check([Float](repeating: 0.001, count: rate), rate: rate), .quiet)
        XCTAssertEqual(VoiceClip.check([Float](repeating: 1.0, count: rate), rate: rate), .clipped)
        XCTAssertEqual(VoiceClip.check([Float](repeating: 0.1, count: rate), rate: rate), .ok)
    }

    func testAnswerViews() throws {
        func answer(_ json: String) throws -> VoiceAnswer { try JSONDecoder().decode(VoiceAnswer.self, from: Data(json.utf8)) }
        let go = Voice.view(try answer(#"{"action":"go","candidates":[{"id":"p1","name":"Pharmacy","score":0.9}]}"#))
        XCTAssertEqual(go.message, "Going to Pharmacy…")
        XCTAssertEqual(go.countdown?.id, "p1")
        XCTAssertFalse(go.urgent)

        let emergency = Voice.view(try answer(#"{"action":"emergency","candidates":[{"id":"e","name":"Emergency"}]}"#))
        XCTAssertTrue(emergency.urgent)

        // two receptions (one per building): the user picks, nothing starts by itself
        let kind = Voice.view(try answer(#"{"action":"go","candidates":[{"id":"r1","name":"Reception","ids":["r1","r2"]}]}"#))
        XCTAssertNil(kind.countdown)
        XCTAssertEqual(kind.message, "Did you mean:")

        let choose = Voice.view(try answer(#"{"action":"choose","candidates":[{"id":"a","name":"A"},{"id":"b","name":"B"},{"id":"c","name":"C"},{"id":"d","name":"D"}]}"#))
        XCTAssertEqual(choose.cards.count, 3)
        XCTAssertNil(choose.countdown)

        XCTAssertTrue(Voice.view(try answer(#"{"action":"missing","missing":"MRI","candidates":[]}"#)).message.hasPrefix("MRI is not on the map"))
        XCTAssertTrue(Voice.view(try answer(#"{"action":"none","candidates":[]}"#)).message.hasPrefix("Sorry"))
    }

    func testRequestBody() throws {
        let c = VoiceClient(host: URL(string: "https://example.test")!)
        let d = try c.body(lang: .ml, places: [VoicePlace(id: "amala-poi-1", name: "Pharmacy", kind: nil, building: "chavara-block")],
                           buildings: [(key: "chavara-block", names: ["Chavara Block"])], wav: Data([1, 2]))
        let o = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual(o["lang"] as? String, "ml")
        XCTAssertEqual(o["wav"] as? String, "AQI=")
        let p = (o["places"] as! [[String: Any]])[0]
        XCTAssertEqual(p["building"] as? String, "chavara-block")
        XCTAssertNil(p["kind"])
        XCTAssertNil(VoiceLang(code: "hi"))
        XCTAssertEqual(VoiceLang(code: "ta"), .ta)
    }

    func testFailureMessages() {
        XCTAssertTrue(Voice.failureMessage(status: 503, error: "busy").contains("busy"))
        XCTAssertTrue(Voice.failureMessage(status: 503, error: "language not ready").contains("not ready"))
        XCTAssertTrue(Voice.failureMessage(status: 0).contains("not available"))
    }
}
