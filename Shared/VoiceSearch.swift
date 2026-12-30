import SwiftUI
import AVFoundation
import WaypinKit

/// Microphone capture to 16 kHz mono floats. Stops by itself 0.9 s after the visitor stops
/// speaking, or after 6 s. Touched from the audio thread, so state sits behind a lock.
final class MicCapture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private let started = Date()
    private var lastLoud = Date()
    private var spoken = false
    private var finished = false
    /// Called once, on the audio thread, when the visitor has finished (or time ran out).
    var onFinish: (() -> Void)?
    /// Called on the audio thread with the loudness (0...1) of each block, for the animation.
    var onLevel: ((Float) -> Void)?

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(VoiceClip.targetRate),
                                            channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw NSError(domain: "voice", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format"])
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [self] buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * outFormat.sampleRate / inFormat.sampleRate) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let channel = out.floatChannelData?[0] else { return }
            process(Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength))))
        }
        engine.prepare()
        try engine.start()
    }

    private func process(_ block: [Float]) {
        lock.lock()
        samples += block
        let level = VoiceClip.rms(block[...])
        let now = Date()
        if level > 0.02 { spoken = true; lastLoud = now }
        let elapsed = now.timeIntervalSince(started)
        let done = !finished && (elapsed >= VoiceClip.maxSeconds || (spoken && elapsed > 0.8 && now.timeIntervalSince(lastLoud) > 0.9))
        if done { finished = true }
        lock.unlock()
        onLevel?(level)
        if done { onFinish?() }
    }

    /// Stops the microphone and returns what was heard.
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        lock.lock(); defer { lock.unlock() }
        finished = true
        return samples
    }
}

/// "Speak Your Destination": listen, send the clip to our server, show the answer.
@MainActor @Observable
final class VoiceSearch {
    enum Phase: Equatable { case idle, listening, finding, answer, failed }

    var phase: Phase = .idle
    var message = ""
    var cards: [Destination] = []
    /// The place that starts by itself when the countdown ends.
    var countdownTarget: Destination?
    var countdown = 0
    var urgent = false
    var level: Float = 0

    private var lang: VoiceLang = .en
    private var capture: MicCapture?
    private var timer: Task<Void, Never>?
    private var onPick: ((Destination) -> Void)?
    private var destinations: [Destination] = []

    private let client = VoiceClient(host: WaypinConfig.voiceHost)
    private let api = WaypinAPI()

    var active: Bool { phase != .idle }

    func begin(language: AppLanguage, destinations: [Destination], onPick: @escaping (Destination) -> Void) {
        self.destinations = destinations
        self.onPick = onPick
        reset()
        let code: String
        switch language { case .english: code = "en"; case .malayalam: code = "ml"; case .tamil: code = "ta"; case .hindi: code = "hi" }
        guard let lang = VoiceLang(code: code) else {
            fail(tr("Voice is not ready in this language yet. Please type the name."))
            return
        }
        self.lang = lang
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                fail("The microphone is off. Allow it in Settings to speak your destination, or type the name.")
                return
            }
            do {
                let cap = MicCapture()
                cap.onFinish = { [weak self] in Task { @MainActor in await self?.finish() } }
                cap.onLevel = { [weak self] l in Task { @MainActor in self?.level = l } }
                try cap.start()
                capture = cap
                phase = .listening
                message = tr("Listening...")
            } catch {
                fail("Microphone not available: \(error.localizedDescription)")
            }
        }
    }

    /// The visitor tapped the mic again, or stopped speaking.
    func finish() async {
        guard phase == .listening, let cap = capture else { return }
        capture = nil
        let samples = cap.stop()
        if let why = Voice.checkMessage(VoiceClip.check(samples)) {
            ClientLog.shared.send("ios-voice", ["ok": false, "lang": lang.rawValue, "error": why, "seconds": Double(samples.count) / Double(VoiceClip.targetRate)])
            fail(why)
            return
        }
        phase = .finding
        message = tr("Finding the place...")
        let code = lang
        let places = destinations.map { VoicePlace(id: $0.key, name: $0.name, kind: $0.kind, building: $0.building) }
        let buildings = ((try? await api.buildings()) ?? []).map { (key: $0.key, names: [$0.name]) }
        switch await client.query(lang: code, places: places, buildings: buildings, samples: samples) {
        case .failed(let text):
            ClientLog.shared.send("ios-voice", ["ok": false, "lang": code.rawValue, "error": text])
            fail(text)
        case .answer(let answer):
            ClientLog.shared.send("ios-voice", ["ok": true, "lang": code.rawValue, "action": answer.action,
                                                "candidates": answer.candidates.count, "serverMs": Int(answer.ms ?? 0)])
            show(Voice.view(answer))
        }
    }

    private func destination(for c: VoiceCandidate) -> Destination? {
        destinations.first { $0.key == c.id || $0.id == c.id }
    }

    private func show(_ v: VoiceView) {
        let found = v.cards.compactMap(destination(for:))
        phase = .answer
        message = v.message
        urgent = v.urgent
        cards = found
        countdownTarget = nil
        if v.cards.isEmpty { phase = .failed; return }
        if found.isEmpty {   // places not on this phone's list
            phase = .failed
            message = "I could not match that to a place. Please type the name."
            return
        }
        if let c = v.countdown, let d = destination(for: c) {
            countdownTarget = d
            countdown = Voice.countdownSeconds
            message = tr("Going to {name}…", ["name": d.name])
            timer = Task { [weak self] in
                while let self, self.countdown > 0 {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                    self.countdown -= 1
                }
                if !Task.isCancelled, let self, let t = self.countdownTarget { self.pick(t) }
            }
        }
    }

    func cancelCountdown() {
        timer?.cancel()
        countdownTarget = nil
        message = tr("Did you mean:")
    }

    func pick(_ d: Destination) {
        let handler = onPick
        reset()
        handler?(d)
    }

    func fail(_ text: String) {
        timer?.cancel()
        _ = capture?.stop(); capture = nil
        phase = .failed
        message = text
        cards = []
        countdownTarget = nil
    }

    /// Close the panel (the X): microphone off, countdown stopped.
    func reset() {
        timer?.cancel()
        _ = capture?.stop(); capture = nil
        phase = .idle
        cards = []
        countdownTarget = nil
        level = 0
    }

}

/// Bottom panel of the Go to screen (Figma "Speak Your Destination").
struct VoicePanel: View {
    @Bindable var voice: VoiceSearch

    var body: some View {
        VStack(spacing: 14) {
            switch voice.phase {
            case .listening, .finding:
                HStack(spacing: 22) {
                    Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(Theme.amalaTeal)
                        .symbolEffect(.variableColor.iterative, isActive: voice.phase == .listening)
                    Button { Task { await voice.finish() } } label: {
                        Image(systemName: "mic").font(.system(size: 54)).foregroundStyle(Theme.amalaTeal)
                            .frame(width: 112, height: 112)
                            .background(Theme.paleTeal, in: Circle())
                            .scaleEffect(1 + CGFloat(min(voice.level * 3, 0.25)))
                            .animation(.easeOut(duration: 0.1), value: voice.level)
                    }
                    .accessibilityLabel("Done speaking")
                    Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(Theme.amalaTeal)
                        .symbolEffect(.variableColor.iterative, isActive: voice.phase == .listening)
                }
                Text(tr("Speak Your Destination")).font(.title.weight(.medium)).foregroundStyle(Theme.amalaTeal)
                Text(tr("Say the location you want to go to")).font(.body)
                Text(voice.message).font(.title3).frame(maxWidth: 260).padding(.vertical, 12)
                    .background(Theme.paleTeal, in: RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
            case .answer, .failed:
                Text(voice.message).font(.title3.weight(.medium))
                    .foregroundStyle(voice.urgent ? .red : .primary).multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                ForEach(voice.cards) { d in
                    Button { voice.pick(d) } label: {
                        Text(d.name).font(.title3).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
                    }
                    .foregroundStyle(.primary)
                }
                if let target = voice.countdownTarget {
                    HStack {
                        Button(tr("Cancel")) { voice.cancelCountdown() }.buttonStyle(.bordered)
                        Button(tr("Start now ({n})", ["n": "\(voice.countdown)"])) { voice.pick(target) }.buttonStyle(.borderedProminent)
                    }
                }
                if voice.phase == .failed {
                    Text(tr("Tap the mic to try again, or type the name.")).font(.subheadline).foregroundStyle(.secondary)
                }
            case .idle:
                EmptyView()
            }
            Button { voice.reset() } label: {
                Image(systemName: "xmark").font(.title2).foregroundStyle(Theme.amalaTeal)
                    .frame(width: 60, height: 60).background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
            .accessibilityLabel(tr("Close"))
            .padding(.top, 6)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(Theme.page)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
    }
}
