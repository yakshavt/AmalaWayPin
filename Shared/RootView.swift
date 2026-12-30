import SwiftUI
import WaypinKit
import WaypinDiagnostics

/// Visitor flow (~/Desktop/amala-ui): Splash, Language, QR scan, Scan guide, Localization,
/// Location found, Go to. Customer-facing only: no debug or console features in the iOS app.
struct RootView: View {
    @Environment(AppModel.self) private var app
    /// "Report an issue" (test builds): long-press the build number.
    @State private var showReport = false

    /// "v0.1.0 (5)": version and build number from the app's Info.plist.
    private static let buildLabel: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "v\(version) (\(build))"
    }()

    var body: some View {
        Group {
            switch app.step {
            case .splash: SplashView()
            case .language: LanguageView()
            case .scan:
                CameraGate(reason: tr("The camera is used to scan the QR code on the wall poster."), backTitle: tr("Skip"),
                           back: { app.step = .guide }) {
                    ScanSheet(onDone: { app.step = .guide }, onSkip: { app.step = .guide })
                }
            case .guide: GuideView()
            case .safety: SafetyView()
            case .locating:
                CameraGate(reason: tr("The camera is used to find where you are and show the way."), backTitle: tr("Back"),
                           back: { app.step = .guide }) { LocateView() }
            case .found: FoundView()
            case .goTo: GoToView()
            case .navigating:
                if let d = app.destination { NavView(destination: d, fix: app.arFix, profile: app.routeProfile, language: app.language).id(d.id) } else { GoToView() }
            }
        }
        .id(app.language)    // the texts are looked up when a screen is built: a new language rebuilds it
        .tint(Theme.amalaTeal)
        // No internet: a pop-up on every screen that needs it. While walking it is a bar (NavView), because the
        // arrows already on the floor keep working.
        .overlay {
            if !NetworkStatus.shared.online, ![.splash, .navigating].contains(app.step) { NoInternetCard() }
        }
        .onChange(of: NetworkStatus.shared.online) { _, online in
            if online, app.step == .goTo, app.destinations.isEmpty { Task { await app.load() } }
        }
        // Build number on every screen, for the test period (the same text goes into the test log). In test
        // builds a long press on it opens "Report an issue" (support ticket with the redacted log bundle).
        .overlay {
            VStack {
                Spacer()
                Text(Self.buildLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.gray.opacity(0.8))
                    .padding(.horizontal, 40).padding(.vertical, 6)
                    .contentShape(Rectangle())
                    #if DEBUG
                    .onLongPressGesture(minimumDuration: 1.0) { showReport = true }
                    #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        #if DEBUG
        .sheet(isPresented: $showReport) {
            ReportIssueView(baseURL: WaypinConfig.host.appendingPathComponent("api-test"), venue: "amala-ims") {
                showReport = false
            }
        }
        #endif
        // The camera runs only on the AR screens; leaving them turns it off (and ends the saved position).
        .onChange(of: app.step) { _, step in
            if ![.locating, .found, .goTo, .navigating].contains(step) { ARHost.shared.pause() }
        }
        .animation(.easeInOut(duration: 0.2), value: app.step)
    }
    
}
