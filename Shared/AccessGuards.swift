import SwiftUI
import AVFoundation
import Network

// What the app needs before it can guide anyone: the camera (asked for before it opens) and the internet.

/// Asks every time before `content` (which opens the camera) is built. The first time it is the iOS permission
/// pop-up; iOS shows that only once, so after it the app's own pop-up asks. Refused in iOS: how to turn it on.
struct CameraGate<Content: View>: View {
    let reason: String
    let backTitle: String
    var back: () -> Void
    @ViewBuilder var content: () -> Content

    /// Allowed for this opening of the camera.
    @State private var allowed = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        switch status {
        case .authorized:
            if allowed {
                content()
            } else {
                CameraAskCard(reason: reason, notNow: back) { allowed = true }
            }
        case .notDetermined:
            Theme.page.ignoresSafeArea()
                .task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)    // the iOS permission pop-up
                    status = AVCaptureDevice.authorizationStatus(for: .video)
                    allowed = status == .authorized    // just answered: do not ask twice
                }
        default:
            CameraOffView(backTitle: backTitle, back: back)
                .onChange(of: scenePhase) { _, phase in    // back from Settings
                    if phase == .active { status = AVCaptureDevice.authorizationStatus(for: .video) }
                }
        }
    }
}

/// The app's own "Allow camera?" pop-up.
struct CameraAskCard: View {
    let reason: String
    var notNow: () -> Void
    var allow: () -> Void

    var body: some View {
        ZStack {
            Theme.page.ignoresSafeArea()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "camera.fill").font(.system(size: 56)).foregroundStyle(Theme.amalaTeal)
                Text(tr("Allow camera?")).font(.title2.weight(.medium))
                Text(reason).font(.body)
                HStack(spacing: 12) {
                    Button(action: notNow) {
                        Text(tr("Not Now")).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(Theme.amalaTeal)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.amalaTeal, lineWidth: 1.5))
                    }
                    Button(action: allow) {
                        Text(tr("Allow")).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(.white)
                            .background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .font(.title3.weight(.medium)).buttonStyle(.plain)
            }
            .foregroundStyle(.black).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: 340)
            .background(.white, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.amalaTeal, lineWidth: 3))
            .padding(.horizontal, 20)
        }
    }
}

struct CameraOffView: View {
    let backTitle: String
    var back: () -> Void

    var body: some View {
        FitScroll {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "camera.fill").font(.system(size: 80)).foregroundStyle(Theme.amalaTeal)
                Text(tr("Camera is off")).font(.largeTitle.weight(.medium)).multilineTextAlignment(.center)
                Text(tr("Allow camera access in Settings to find where you are."))
                    .font(.title3).multilineTextAlignment(.center)
                Button {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                } label: {
                    Text(tr("Open Settings")).font(.title2).frame(maxWidth: 280, minHeight: 56).foregroundStyle(.white)
                        .background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                }
                Button(action: back) {
                    Text(backTitle).font(.title3).frame(minWidth: 120, minHeight: 44).foregroundStyle(Theme.amalaTeal)
                }
                Spacer()
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 32).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .background(Theme.page.ignoresSafeArea())
    }
}

/// Whether the phone has a network connection.
@MainActor @Observable
final class NetworkStatus {
    static let shared = NetworkStatus()

    private(set) var online = true
    private let monitor = NWPathMonitor()
    private var pending: Task<Void, Never>?

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.changed(ok) }
        }
        monitor.start(queue: DispatchQueue(label: "waypin.network"))
    }

    /// Back online counts at once; offline only after 1.5 s, so changing from Wi-Fi to mobile data shows nothing.
    private func changed(_ ok: Bool) {
        pending?.cancel()
        if ok { online = true; return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.online = false }
        }
    }

    func checkAgain() { if monitor.currentPath.status == .satisfied { changed(true) } }
}

/// Pop-up over a screen while there is no internet. It goes away by itself when the connection is back.
struct NoInternetCard: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "wifi.slash").font(.system(size: 64)).foregroundStyle(Theme.amalaTeal)
                Text(tr("No Internet Connection")).font(.title2.weight(.medium))
                Text(tr("This app needs the internet to find where you are and show the way. Turn on Wi-Fi or mobile data."))
                    .font(.body)
                Button { NetworkStatus.shared.checkAgain() } label: {
                    Text(tr("Try Again")).font(.title3.bold()).foregroundStyle(.white)
                        .frame(maxWidth: 220, minHeight: 54).background(Theme.amalaTeal, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.black).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: 340)
            .background(.white, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.amalaTeal, lineWidth: 3))
            .padding(.horizontal, 20)
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The same message as a slim bar, where a pop-up would cover the arrows or a sheet.
struct NoInternetBar: View {
    var body: some View {
        Label(tr("No Internet Connection"), systemImage: "wifi.slash")
            .font(.subheadline.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color(red: 0.72, green: 0.16, blue: 0.16), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Fills the screen like a plain stack, and scrolls when the screen is too small or the text too large.
struct FitScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { g in
            ScrollView { content().frame(maxWidth: .infinity, minHeight: g.size.height) }
                .scrollBounceBehavior(.basedOnSize)
        }
    }
}
