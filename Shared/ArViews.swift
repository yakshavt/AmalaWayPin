import SwiftUI
import ARKit
import RealityKit
import WaypinKit
import WaypinDiagnostics

/// ARKit session settings for the app: world tracking, and the occlusion the phone can do.
/// People hide the arrows on every phone with the A12 chip or later; on LiDAR phones the room
/// (walls, stairs, furniture) hides them too. The iPhone 13 has no LiDAR, so there only people do.
@MainActor
func configureAR(_ view: ARView) {
    guard ARWorldTrackingConfiguration.isSupported else { return }
    let config = ARWorldTrackingConfiguration()
    if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
        config.frameSemantics.insert(.personSegmentationWithDepth)
    }
    if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
        config.sceneReconstruction = .mesh
        view.environment.sceneUnderstanding.options.insert(.occlusion)
    }
    view.session.run(config)
}

/// The one AR view and session of the app. The camera stays on from "Finding where you are" to the
/// end of the walk, so ARKit's world does not change between screens: the position found at the start
/// is still valid when the visitor picks a place, and the arrows appear at once. A screen takes the
/// frames while it is on show; leaving the AR screens pauses the camera.
@MainActor
final class ARHost: NSObject, ARSessionDelegate {
    static let shared = ARHost()

    let view: ARView
    /// Who gets the frames: the screen now on show (`owner` stops an old screen clearing a new one's).
    var handler: ((ARFrame) -> Void)?
    var owner: UUID?
    /// Changes whenever ARKit's world may have changed (paused, interrupted, tracking lost): a position
    /// found under an older generation does not apply any more.
    private(set) var generation = 0
    private var running = false

    override init() {
        view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions.insert(.disableMotionBlur)
        super.init()
        view.session.delegate = self
    }

    func start() {
        guard !running else { return }
        running = true
        configureAR(view)
    }

    func pause() {
        guard running else { return }
        running = false
        generation += 1
        view.session.pause()
        handler = nil
        owner = nil
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        MainActor.assumeIsolated { handler?(frame) }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated {
            generation += 1
            ClientLog.shared.send("ios-ar", ["event": "interruptionEnded", "generation": generation])
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            generation += 1
            ClientLog.shared.send("ios-ar", ["event": "failed", "error": error.localizedDescription, "generation": generation])
            running = false
            start()
        }
    }

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        MainActor.assumeIsolated {
            var d: [String: Any] = ["event": "tracking", "generation": generation]
            switch camera.trackingState {
            case .notAvailable: d["state"] = "notAvailable"; generation += 1; d["generation"] = generation
            case .limited(let reason): d["state"] = "limited"; d["reason"] = "\(reason)"
            case .normal: d["state"] = "normal"
            }
            ClientLog.shared.send("ios-ar", d)
            DiagLog.shared.setTracking([d["state"] as? String, d["reason"] as? String].compactMap { $0 }.joined(separator: ": "))
        }
    }
}

/// Live ARKit camera (the shared RealityKit view, no content); reports every frame to `onFrame`.
struct ARCameraView: UIViewRepresentable {
    var onFrame: (ARFrame) -> Void = { _ in }

    final class Coordinator { let id = UUID() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let host = ARHost.shared
        host.start()
        host.owner = context.coordinator.id
        host.handler = onFrame
        return host.view
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        let host = ARHost.shared
        if host.owner == context.coordinator.id { host.handler = onFrame }
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        let host = ARHost.shared
        if host.owner == coordinator.id { host.handler = nil; host.owner = nil }
    }
}

/// The Amala teal used for the route arrows.
private let tealUIColor = UIColor(red: 0.01, green: 0.58, blue: 0.66, alpha: 1)

/// Live ARKit camera with the route drawn as arrows on the floor, and the destination pin.
struct ArNavView: UIViewRepresentable {
    let model: NavModel
    let route: [Vec3d]
    let version: Int
    let destinationName: String
    let showMarker: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> ARView {
        let host = ARHost.shared
        host.start()
        let c = context.coordinator
        c.view = host.view
        host.owner = c.id
        host.handler = { [weak c] frame in c?.frame(frame) }
        return host.view
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.removeContent()
        let host = ARHost.shared
        if host.owner == coordinator.id { host.handler = nil; host.owner = nil }
    }

    func updateUIView(_ view: ARView, context: Context) {
        let c = context.coordinator
        c.markerOn = showMarker
        guard c.version != version else { return }
        c.version = version
        c.rebuild(in: view, route: route, destinationName: destinationName)
    }

    @MainActor
    final class Coordinator {
        let model: NavModel
        let id = UUID()
        weak var view: ARView?
        var version = -1
        var markerOn = false
        private var anchor: AnchorEntity?
        private var arrows: [(entity: ModelEntity, shown: Float)] = []
        private var marker: Entity?
        private var card: Entity?

        init(model: NavModel) { self.model = model }

        func frame(_ frame: ARFrame) {
            model.offer(frame)
            updateVisibility(eye: frame.camera.transform.columns.3)
        }

        func removeContent() {
            if let anchor, let view { view.scene.removeAnchor(anchor) }
            anchor = nil
            arrows = []
            marker = nil
            card = nil
        }

        // MARK: building the route

        func rebuild(in view: ARView, route: [Vec3d], destinationName: String) {
            removeContent()
            let anchor = AnchorEntity(world: .zero)
            for (point, dir) in samples(route) {
                let arrow = ModelEntity(mesh: Self.chevron, materials: [Self.material(opacity: 1)])
                // On stairs (a slope over 0.2) the arrow floats 15 cm above the route line: that line is a
                // straight pitch through the flight and the treads can lie a little above it.
                let slope = abs(dir.y) / max(0.001, (dir.x * dir.x + dir.z * dir.z).squareRoot())
                let p = simd_float3(Float(point.x), Float(point.y) + (slope > 0.2 ? 0.15 : 0.03), Float(point.z))
                let d = simd_normalize(simd_float3(Float(dir.x), Float(dir.y), Float(dir.z)))
                arrow.look(at: p + d, from: p, upVector: [0, 1, 0], relativeTo: nil)   // tip (-z) along the route
                anchor.addChild(arrow)
                arrows.append((arrow, 1))
            }
            if let end = route.last { anchor.addChild(makeMarker(name: destinationName, at: end)) }
            view.scene.addAnchor(anchor)
            self.anchor = anchor
        }

        /// Points every 1.2 m along the route (first 45 m), with the direction of the segment.
        private func samples(_ pts: [Vec3d]) -> [(Vec3d, Vec3d)] {
            var out: [(Vec3d, Vec3d)] = []
            var next = 0.0, walked = 0.0
            guard pts.count > 1 else { return out }
            for i in 1..<pts.count {
                let a = pts[i - 1], d = pts[i] - pts[i - 1]
                let len = d.length
                if len < 1e-6 { continue }
                while next <= walked + len, next <= 45 {
                    let f = (next - walked) / len
                    out.append((Vec3d(a.x + d.x * f, a.y + d.y * f, a.z + d.z * f), d))
                    next += 1.2
                }
                walked += len
            }
            return out
        }

        /// The chevron: a flat shape on the floor, tip towards -z. Two triangles fill each wing;
        /// every triangle is listed for both sides so it shows from above and below.
        static let chevron: MeshResource = {
            // outline in (x, forward): tip, right wing, inner right, notch, inner left, left wing
            let tip = SIMD3<Float>(0, 0, -0.22)
            let right = SIMD3<Float>(0.22, 0, 0.08)
            let innerRight = SIMD3<Float>(0.14, 0, 0.14)
            let notch = SIMD3<Float>(0, 0, -0.02)
            let innerLeft = SIMD3<Float>(-0.14, 0, 0.14)
            let left = SIMD3<Float>(-0.22, 0, 0.08)
            var d = MeshDescriptor(name: "chevron")
            d.positions = MeshBuffers.Positions([tip, right, innerRight, notch, innerLeft, left])
            let tris: [UInt32] = [0, 1, 3,   0, 3, 5,   1, 2, 3,   5, 3, 4]
            d.primitives = .triangles(tris + tris.chunked(3).flatMap { $0.reversed() })
            return (try? MeshResource.generate(from: [d])) ?? MeshResource.generateBox(size: 0.1)
        }()

        static func material(opacity: Float) -> UnlitMaterial {
            var m = UnlitMaterial(color: tealUIColor)
            if opacity < 0.99 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
            return m
        }

        // MARK: destination pin

        /// A white disc on the floor, a thin pole, and a name card that turns to face the visitor.
        private func makeMarker(name: String, at p: Vec3d) -> Entity {
            let root = Entity()
            root.position = simd_float3(Float(p.x), Float(p.y), Float(p.z))
            let white = UnlitMaterial(color: .white)
            // a flat plane in the floor plane with rounded corners as wide as the plane is: a disc
            let disc = ModelEntity(mesh: .generatePlane(width: 0.56, depth: 0.56, cornerRadius: 0.28), materials: [white])
            disc.position = [0, 0.01, 0]
            root.addChild(disc)
            let pole = ModelEntity(mesh: .generateBox(size: [0.02, 1.3, 0.02]), materials: [white])
            pole.position = [0, 0.66, 0]
            root.addChild(pole)
            let renderer = ImageRenderer(content: MarkerCard(name: name))
            renderer.scale = 3
            if let image = renderer.uiImage?.cgImage,
               let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) {
                let aspect = Float(image.height) / Float(image.width)
                var m = UnlitMaterial()
                m.color = .init(tint: .white, texture: .init(texture))
                // 0.5 m wide: a name card, not a billboard (0.9 m, growing to 3x, filled the screen)
                let plane = ModelEntity(mesh: .generatePlane(width: 0.5, height: 0.5 * aspect), materials: [m])
                plane.position = [0, 1.3 + 0.25 * aspect, 0]
                root.addChild(plane)
                card = plane
            }
            marker = root
            return root
        }

        // MARK: every frame

        /// Arrows fade in over the first 3 m and out between 8 and 11 m from the phone: far arrows seen
        /// edge-on piled up as streaks and the nearest one filled the bottom of the screen. The name card
        /// grows a little with distance (up to 1.6x) and turns to face the visitor.
        private func updateVisibility(eye e: SIMD4<Float>) {
            let eye = simd_float3(e.x, e.y, e.z)
            for i in arrows.indices {
                let d = simd_distance(arrows[i].entity.position(relativeTo: nil), eye)
                let o = min(d / 3, 1) * min(max(1 - (d - 8) / 3, 0), 1)
                if abs(o - arrows[i].shown) > 0.04 {
                    arrows[i].shown = o
                    arrows[i].entity.isEnabled = o > 0.03
                    arrows[i].entity.model?.materials = [Self.material(opacity: o)]
                }
            }
            guard let marker else { return }
            marker.isEnabled = markerOn
            if markerOn, let card {
                let s = min(max(simd_distance(marker.position(relativeTo: nil), eye) / 6, 1), 1.6)
                card.scale = simd_float3(repeating: s)
                // a plane faces +z; turn that side towards the phone, upright
                let here = card.position(relativeTo: nil)
                card.look(at: SIMD3(eye.x, here.y, eye.z), from: here, upVector: [0, 1, 0], relativeTo: nil)
                card.orientation = card.orientation(relativeTo: nil) * simd_quatf(angle: .pi, axis: [0, 1, 0])
            }
        }
    }
}

private extension Array {
    func chunked(_ n: Int) -> [[Element]] {
        stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) }
    }
}
