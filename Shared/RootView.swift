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
            case .scan: ScanSheet(onDone: { app.step = .guide }, onSkip: { app.step = .guide })
            case .guide: GuideView()
            case .safety: SafetyView()
            case .locating: LocateView()
            case .found: FoundView()
            case .goTo: GoToView()
            case .navigating:
                if let d = app.destination { NavView(destination: d, fix: app.arFix, profile: app.routeProfile, language: app.language).id(d.id) } else { GoToView() }
            }
        }
        .id(app.language)    // the texts are looked up when a screen is built: a new language rebuilds it
        .tint(Theme.amalaTeal)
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
