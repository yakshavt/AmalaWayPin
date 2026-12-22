import AVFoundation
import UIKit
import WaypinKit

/// Plays the guidance lines: clips made in advance on our own server by an open-source TTS model
/// (docs/plans/turn-by-turn-voice.md 2.2), never the phone's or a cloud voice. Vibration always; the
/// voice unless the visitor turned it off. A line with no clip (a language without clips yet, a
/// place without a spoken name) is shown and buzzed only. Same files and rules as webxr/src/speaker.ts:
/// `<host>/voice/<lang>/manifest.json` lists `{clips: {text: file}}`; a clip is fetched whole.
@MainActor
final class ClipSpeaker {
    static let shared = ClipSpeaker()

    private var manifests: [GuidanceText.Lang: [String: String]] = [:]
    private var loading: Set<GuidanceText.Lang> = []
    private var clips: [String: Data] = [:]
    private var player: AVAudioPlayer?
    private var playing: String?
    private var queued: String?
    private let base = WaypinConfig.voiceHost.appendingPathComponent("voice")

    /// Lines that cut in: the turn is now, the visitor is on a new floor, or has arrived.
    private static let urgent: Set<Say.Kind> = [.now, .arrive, .floor]

    static func lang(_ l: AppLanguage) -> GuidanceText.Lang { l.guidanceLang }

    /// A guidance line: vibration always, the voice when `enabled` and the clip exists.
    func say(_ s: Say, lang: GuidanceText.Lang, enabled: Bool) {
        buzz(s.buzz)
        let text = GuidanceText.speak(lang, key: s.key, params: s.params)
        let haveClip = text.flatMap { manifests[lang]?[$0] } != nil
        ClientLog.shared.send("ios-say", ["key": s.key, "kind": "\(s.kind)", "voice": enabled, "text": text ?? NSNull(),
                                          "clip": haveClip, "lang": lang.rawValue])
        guard enabled, let text else { return }
        Task {
            await loadManifest(lang)
            guard let file = manifests[lang]?[text] else { return }
            guard let data = await fetch(text: text, lang: lang, file: file) else { return }
            if playing != nil && !Self.urgent.contains(s.kind) { queued = text; clips[text] = data; return }
            play(data, text: text)
        }
    }

    /// Fetches the clips for lines the walk will probably need, so they play without a wait.
    func preload(_ lines: [Say], lang: GuidanceText.Lang) {
        Task {
            await loadManifest(lang)
            for s in lines {
                guard let text = GuidanceText.speak(lang, key: s.key, params: s.params),
                      let file = manifests[lang]?[text], clips[text] == nil else { continue }
                _ = await fetch(text: text, lang: lang, file: file)
            }
        }
    }

    func stop() {
        queued = nil
        playing = nil
        player?.stop()
    }

    // MARK: private

    private func loadManifest(_ lang: GuidanceText.Lang) async {
        guard manifests[lang] == nil, !loading.contains(lang) else { return }
        loading.insert(lang)
        defer { loading.remove(lang) }
        guard let (data, res) = try? await URLSession.shared.data(from: base.appendingPathComponent(lang.rawValue).appendingPathComponent("manifest.json")),
              (res as? HTTPURLResponse)?.statusCode == 200,
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let c = o["clips"] as? [String: String] else {
            manifests[lang] = [:]       // none for this language yet: no voice, banner and buzz only
            return
        }
        manifests[lang] = c
    }

    private func fetch(text: String, lang: GuidanceText.Lang, file: String) async -> Data? {
        if let have = clips[text] { return have }
        let url = base.appendingPathComponent(lang.rawValue).appendingPathComponent(file)
        guard let (data, res) = try? await URLSession.shared.data(from: url),
              (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        clips[text] = data
        return data
    }

    private func play(_ data: Data, text: String) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: data)
            let done = ClipDelegate { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.playing = nil
                    if let q = self.queued, let d = self.clips[q] { self.queued = nil; self.play(d, text: q) }
                }
            }
            p.delegate = done
            player?.stop()
            player = p
            objc_setAssociatedObject(p, &ClipDelegate.key, done, .OBJC_ASSOCIATION_RETAIN)
            playing = text
            p.play()
        } catch {
            playing = nil
            ClientLog.shared.send("ios-say", ["error": "play", "message": error.localizedDescription])
        }
    }

    /// The buzz pattern (ms on/off, as navigator.vibrate): one tap per "on" stretch.
    private func buzz(_ pattern: [Int]) {
        guard !pattern.isEmpty else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        Task {
            for (i, ms) in pattern.enumerated() {
                if i % 2 == 0 { generator.impactOccurred() }
                try? await Task.sleep(nanoseconds: UInt64(max(ms, 40)) * 1_000_000 + 60_000_000)
            }
        }
    }
}

private final class ClipDelegate: NSObject, AVAudioPlayerDelegate {
    nonisolated(unsafe) static var key = 0
    let finished: () -> Void
    init(_ finished: @escaping () -> Void) { self.finished = finished }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { finished() }
}
