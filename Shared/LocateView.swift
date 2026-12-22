import SwiftUI
import ARKit
import CoreImage
import WaypinKit

/// Pixel buffer handed to a background task (read only).
struct FrameData: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let intrinsics: simd_float3x3
    let resolution: CGSize
    var transform: simd_float4x4 = matrix_identity_float4x4
}

/// Turns an ARKit frame into an upright JPEG with matching intrinsics.
/// ARKit's captured image is landscape (home button right); the portrait screen needs it turned
/// 90 degrees clockwise, and the intrinsics turn with it (UprightImage, same as the Unity SDK).
///
/// The photo is sent at 1024 px on the long side, with the intrinsics scaled to match: the localizer
/// shrinks every query to 1024 px anyway (its `resize_max`), and the 1440x1920 photo made each request
/// take 3-11 s on 4G (test log 30 Nov, 07:31-07:33) where the match itself takes 0.5 s.
func makeReading(_ f: FrameData, longSide: Double = 1024) -> CameraReading? {
    let w = Int(f.resolution.width), h = Int(f.resolution.height)
    var image = CIImage(cvPixelBuffer: f.buffer).oriented(.right)
    let upright = UprightImage.size(w: w, h: h, .portrait)
    let scale = min(1, longSide / Double(max(upright.width, upright.height)))
    if scale < 1 {
        let filter = CIFilter(name: "CILanczosScaleTransform")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(scale, forKey: kCIInputScaleKey)
        filter?.setValue(1.0, forKey: kCIInputAspectRatioKey)
        if let out = filter?.outputImage { image = out }
    }
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let jpeg = CIContext().jpegRepresentation(
              of: image, colorSpace: space,
              options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8])
    else { return nil }
    let k = Intrinsics(fx: Double(f.intrinsics[0][0]), fy: Double(f.intrinsics[1][1]),
                       cx: Double(f.intrinsics[2][0]), cy: Double(f.intrinsics[2][1]))
    let turned = UprightImage.turn(k, w: w, h: h, .portrait)
    let sentW = Int((Double(upright.width) * scale).rounded()), sentH = Int((Double(upright.height) * scale).rounded())
    return CameraReading(jpeg: jpeg, width: sentW, height: sentH,
                         k: scale < 1 ? turned.scaled(fromW: upright.width, fromH: upright.height, toW: sentW, toH: sentH) : turned)
}

/// Finds where the visitor stands: ARKit camera, one frame at a time to the localizer.
@MainActor @Observable
final class LocateModel {
    enum Phase { case starting, looking, found, failed }

    var phase: Phase = .starting
    var hint = tr("Look forward") + "\n" + tr("Move your device slowly")
    var status = tr("Locating your position...")
    var misses = 0

    private let api = WaypinAPI()
    private let localizer = Localizer()
    private var mapIds: [String] = []
    private var places: [Place] = []
    private var busy = false
    private var gate = SteadyGate()
    /// No fix after this long: the "Location Not Found" page.
    private var startedAt = Date()
    private static let giveUpSeconds = 45.0
    private var lastSent = Date.distantPast
    /// Told once when a fix is found: the nearest place name, its floor, and the position as an
    /// alignment of ARKit's world to the map (kept so navigation can start from it).
    var onFound: ((String?, Int?, ArFix?) -> Void)?
    private var buildings: [Building] = []
    /// Weak answers (under 120 inliers) are only believed when three in a row agree (13 Nov AR rule).
    private var weakAnswers: [Vec3d] = []
    private static let strongInliers = 120.0

    /// Which maps to try: the poster's building first, then the others (at most three).
    func prepare(poster: Poster?) async {
        guard mapIds.isEmpty else { phase = .looking; return }
        do {
            let buildings = try await api.buildings().filter { $0.vpsMap != nil }
            self.buildings = buildings
            let first = buildings.first { $0.key == poster?.building }
            let ordered = ([first].compactMap { $0 } + buildings.filter { $0.key != first?.key })
            mapIds = Array(ordered.compactMap(\.vpsMap).prefix(Headers.maxMapCandidates))
            if mapIds.isEmpty { fail(tr("Navigation is not available right now.")) } else { phase = .looking }
        } catch {
            fail(tr("Could not reach the navigation server."))
        }
    }

    /// What the Location Not Found page says when something specific went wrong (no network, no maps).
    var failureText: String?

    private func fail(_ text: String) {
        phase = .failed
        failureText = text
        status = text
    }

    func retry() {
        phase = .looking
        failureText = nil
        startedAt = Date()
        weakAnswers = []
        misses = 0
        status = tr("Locating your position...")
    }

    /// Called for every ARKit frame; sends at most one frame every 1.5 s while looking.
    func offer(buffer: CVPixelBuffer, intrinsics: simd_float3x3, resolution: CGSize, transform: simd_float4x4) {
        // Send only while the view is not turning fast (a blurred photo is answered "could not localize");
        // after 4 s without a steady moment, send anyway.
        if phase == .looking, Date().timeIntervalSince(startedAt) > Self.giveUpSeconds {
            ClientLog.shared.send("ios-locate-gaveup", ["seconds": Int(Self.giveUpSeconds), "misses": misses])
            phase = .failed
        }
        let steady = gate.update(time: Date().timeIntervalSinceReferenceDate,
                                 forward: SIMD3(-transform.columns.2.x, -transform.columns.2.y, -transform.columns.2.z))
        let since = Date().timeIntervalSince(lastSent)
        guard phase == .looking, !busy, since >= 1.5, steady || since >= 4 else { return }
        busy = true
        lastSent = Date()
        let frame = FrameData(buffer: buffer, intrinsics: intrinsics, resolution: resolution, transform: transform)
        let ids = mapIds
        let generation = ARHost.shared.generation
        Task {
            let reading = await Task.detached { makeReading(frame) }.value
            if let reading {
                let result = await localizer.localize(reading, mapIds: ids)
                await handle(result, camera: arMatrix(frame.transform), generation: generation)
            }
            busy = false
        }
    }

    private func handle(_ r: LocalizeResult, camera: Mat4d, generation: Int) async {
        guard phase == .looking else { return }
        ClientLog.shared.localize(r, phase: "locate")
        guard r.ok, let pos = r.position, let mapFromCv = r.mapFromCv else {
            misses += 1
            if misses >= 4 { status = tr("Walk a few steps and point at a corridor, a sign or a poster.") }
            return
        }
        // A strong answer (120+ inliers) is believed at once; a weaker one only when three in a row agree.
        if (r.inliers ?? 0) < Self.strongInliers {
            weakAnswers = Array((weakAnswers + [pos]).suffix(3))
            let agree = weakAnswers.count == 3 && weakAnswers.allSatisfy {
                (($0.x - pos.x) * ($0.x - pos.x) + ($0.y - pos.y) * ($0.y - pos.y)).squareRoot() <= 3
            }
            guard agree else {
                misses += 1
                if misses >= 4 { status = tr("Walk a few steps and point at a corridor, a sign or a poster.") }
                return
            }
        }
        if let map = r.mapId, places.isEmpty {
            places = (try? await api.places(vpsMap: map)) ?? []
        }
        phase = .found
        let p = Venue.nearest(to: pos, in: places)
        let fix = r.mapId.map {
            ArFix(vpsMap: $0, arFromMap: ArAlign.arFromMap(arFromCamera: camera, mapFromCv: mapFromCv),
                  mapIds: mapIds, buildings: buildings, generation: generation, at: Date())
        }
        onFound?(p?.name, p?.floor, fix)
    }
}

/// Figma "Localization Screen": camera, "Look forward / Move your device slowly", spinner,
/// "Locating your position...", Stop Camera.
struct LocateView: View {
    @Environment(AppModel.self) private var app
    @State private var model = LocateModel()
    @State private var spin = false

    var body: some View {
        if model.phase == .failed {
            LocationNotFoundView(message: model.failureText) { model.retry() }
        } else {
            camera
        }
    }

    private var camera: some View {
        ZStack {
            ARCameraView { frame in
                model.offer(buffer: frame.capturedImage, intrinsics: frame.camera.intrinsics,
                            resolution: frame.camera.imageResolution, transform: frame.camera.transform)
            }
            .ignoresSafeArea()

            VStack(spacing: 18) {
                Spacer()
                Text(model.hint)
                    .font(.title3).multilineTextAlignment(.center).foregroundStyle(.white)
                    .shadow(radius: 4)
                Image(systemName: "circle.dotted").font(.system(size: 54)).foregroundStyle(Theme.amalaTeal)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 1.6).repeatForever(autoreverses: false), value: spin)
                Text(model.status)
                    .font(.body).multilineTextAlignment(.center).foregroundStyle(.white)
                    .shadow(radius: 4).padding(.horizontal, 24)
                Button { app.step = .guide } label: {
                    Label(tr("Stop Camera"), systemImage: "camera")
                        .font(.title3).frame(minWidth: 220).padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent).tint(Theme.amalaTeal)
                .padding(.bottom, 36)
            }
        }
        .task {
            spin = true
            model.onFound = { name, floor, fix in app.localized(name: name, floor: floor, fix: fix) }
            await model.prepare(poster: app.poster)
        }
    }
}
