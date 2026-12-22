import Foundation
import Observation
import WaypinKit
import WaypinDiagnostics

/// Screens of the visitor flow (~/Desktop/amala-ui): Splash, Language, QR scan, Scan guide,
/// Localization, Location found, Go to.
enum Step { case splash, language, scan, guide, safety, locating, found, goTo, navigating }

/// The language the visitor picked. Screens are English for now; the choice is kept for the
/// translated texts and voice (strings come from the CMS later).
enum AppLanguage: String, CaseIterable, Identifiable {
    case english, malayalam, tamil, hindi
    var id: String { rawValue }
    /// The language of the guidance voice and of the screen texts.
    var guidanceLang: GuidanceText.Lang {
        switch self {
        case .english: .en
        case .malayalam: .ml
        case .tamil: .ta
        case .hindi: .hi
        }
    }

    var label: String {
        switch self {
        case .english: "English"
        case .malayalam: "മലയാളം"
        case .tamil: "தமிழ்"
        case .hindi: "हिन्दी"
        }
    }
}

/// The position found at the start, as ARKit's world <- map. It stays valid while the AR camera keeps
/// running (same `generation`), so navigation can start from it at once instead of finding the visitor again.
struct ArFix {
    let vpsMap: String
    let arFromMap: Mat4d
    let mapIds: [String]
    let buildings: [Building]
    let generation: Int
    let at: Date

    /// Worth starting from: not stale. Whether the AR world is still the same one is not checked as a
    /// condition (30 Nov test: the check threw away fixes that were fine). If the world did change, the
    /// first new localizer answer is far from where tracking puts the phone, the fix judge holds it as
    /// a jump, and the arrows are corrected as soon as the answers agree, no later than before.
    @MainActor var isValid: Bool { Date().timeIntervalSince(at) < 600 }

    /// For the log: has the AR world been reset since the fix was found?
    @MainActor var sameWorld: Bool { generation == ARHost.shared.generation }
}

/// What the visitor sees: where they are (from the poster that opened the app) and where they can go.
@MainActor @Observable
final class AppModel {
    var step: Step = .splash {
        didSet { if step != oldValue { ClientLog.shared.send("ios-step", ["step": "\(step)", "language": language.rawValue]) } }
    }
    var language: AppLanguage = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .english {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }
    var poster: Poster?
    var destinations: [Destination] = []
    var loading = false
    var loadError: String?
    /// Where the visitor stands, once localized.
    var hereName: String?
    var hereFloor: Int?
    /// Where the visitor was found, kept for navigation to start from.
    var arFix: ArFix?
    /// The place the visitor chose to walk to.
    var destination: Destination?
    /// "Lift" chosen on the Directions sheet: ask the server for the step-free route.
    var stepFree = false
    /// The server's route profile names (db/import_amala.py): "default" and "step-free".
    var routeProfile: String { stepFree ? "step-free" : "default" }

    private let api = WaypinAPI()

    /// The App Clip / app was opened from a poster link: that is the QR scan.
    func open(url: URL) {
        // Tester link (waypin-test://open#rk=wpr_...&tt=...): the key is kept for support tickets only, never logged.
        if TicketAuthStore.ingest(url: url) { DiagLog.shared.log(.info, "support", "tester link accepted (report key stored)") }
        if let p = Poster(url: url) {
            poster = p
            if step == .scan { step = .guide }
        }
    }

    /// A scanned QR code. Returns false if it is not a poster code.
    func scan(text: String) -> Bool {
        guard let p = Poster(text: text) else { return false }
        poster = p
        return true
    }

    func afterLanguage() { step = poster == nil ? .scan : .guide }

    /// Navigation corrected the alignment: later walks start from the newest one.
    func refreshFix(_ a: Mat4d) {
        guard let f = arFix else { return }
        arFix = ArFix(vpsMap: f.vpsMap, arFromMap: a, mapIds: f.mapIds, buildings: f.buildings, generation: f.generation, at: Date())
    }

    func localized(name: String?, floor: Int?, fix: ArFix?) {
        hereName = name
        hereFloor = floor
        arFix = fix
        step = .found
    }

    func load() async {
        guard !loading else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            destinations = try await api.destinations()
        } catch {
            loadError = "Could not load places. Check your connection and try again."
        }
    }
}
