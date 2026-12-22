import SwiftUI
import AVFoundation

/// Camera view that reports the first QR code it sees. Customer-facing only.
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void
    var onDenied: () -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onCode = onCode
        c.onDenied = onDenied
        return c
    }
    func updateUIViewController(_ vc: ScannerController, context: Context) {}
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onDenied: (() -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.configure() : self.onDenied?() }
            }
        default: onDenied?()
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { onDenied?(); return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning { session.stopRunning() }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !done,
              let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        done = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onCode?(code)
    }
}

/// Full-screen scan sheet: guide text, camera, and a message if the code is not one of ours.
struct ScanSheet: View {
    @Environment(AppModel.self) private var model
    var onDone: () -> Void
    var onSkip: () -> Void
    @State private var denied = false
    @State private var unknown = false
    @State private var scannerID = UUID()

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if denied {
                    ContentUnavailableView {
                        Label(tr("Camera is off"), systemImage: "camera.fill")
                    } description: {
                        Text(tr("Allow camera access in Settings to scan the poster, or pick a place from the list."))
                    } actions: {
                        Button(tr("Open Settings")) {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    }
                } else {
                    QRScannerView(onCode: handle, onDenied: { denied = true })
                        .id(scannerID)
                        .ignoresSafeArea()
                    Text(unknown ? tr("That QR code is not an Amala poster. Try another one.") : tr("Point the camera at the QR code on the wall poster"))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .padding()
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                }
            }
            .navigationTitle(tr("Scan poster"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Skip")) { onSkip() } } }
        }
    }

    private func handle(_ text: String) {
        if model.scan(text: text) {
            onDone()
        } else {
            unknown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { scannerID = UUID() }
        }
    }
}
