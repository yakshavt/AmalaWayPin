#if DEBUG
import SwiftUI
import WaypinKit

// Every screen with sample data, for Xcode's preview canvas (Option + Command + Return): no need to be in the
// hospital. The camera area is black, because a preview has no camera. Debug builds only.

@MainActor
enum PreviewScreens {
    /// Visitor at the Main Lobby, with a few places to choose from. Nothing is sent to the test log.
    static func app(floor: Int = 1) -> AppModel {
        ClientLog.shared.configure(build: "preview", device: [:], enabled: false)
        let m = AppModel()
        m.hereName = "Main Lobby"
        m.hereFloor = floor
        m.destinations = [place("Administrative office", 2), place("Cafeteria", 1), place("Gynaecology", 1),
                          place("Ip pharmacy", 1), place("Microbiology", 1), place("Reception", 1)]
        return m
    }

    static func place(_ name: String, _ floor: Int) -> Destination {
        let json = #"{"id":"\#(name)","key":"\#(name)","name":"\#(name)","floor":"chavara-block/\#(floor)"}"#
        return try! JSONDecoder().decode(Destination.self, from: Data(json.utf8))
    }

    /// 6 m ahead, a right turn, then the lift or stairs up to floor 2.
    static func route(_ kind: String) -> Route {
        let json = """
        {"total_m": 34, "legs": [
          {"kind": "walk", "length_m": 16, "map": [[0,0,0],[6,0,0],[6,-10,0]]},
          {"kind": "\(kind)", "length_m": 4, "map": [[6,-10,0],[6,-14,4]]},
          {"kind": "walk", "length_m": 14, "map": [[6,-14,4],[20,-14,4]]}]}
        """
        return try! Routes.parse(Data(json.utf8))
    }

    static let floors = try! JSONDecoder().decode([FloorInfo].self, from: Data("""
        [{"key":"1","name":"Floor 1","number":1,"elevation_m":0},{"key":"2","name":"Floor 2","number":2,"elevation_m":4}]
        """.utf8))

    static func navigation(_ set: (NavModel) -> Void) -> some View {
        let app = app()
        // a made-up position, so the screen does not ask the server for one
        let fix = ArFix(vpsMap: "preview", arFromMap: .identity, mapIds: ["preview"], buildings: [],
                        generation: ARHost.shared.generation, at: Date())
        let model = NavModel(destination: place("Ip pharmacy", 1), start: fix)
        model.phase = .navigating
        model.metresLeft = 34
        model.progress = 0.4
        set(model)
        return NavView(preview: model).environment(app)
    }

    static func walking() -> some View {
        navigation { m in
            m.turnAngle = 0.6
            m.turn = Guidance(floorOfZ: { _ in 1 }).update(
                route: route("lift").ahead(of: Vec3d(0, 0, 0)), radius: 2, now: 0,
                destination: (id: "preview", name: "Ip pharmacy")).banner
        }
    }

    static func levelChange(_ kind: String) -> some View {
        navigation { $0.pending = LevelChanges.find(in: route(kind), floors: floors).first }
    }

    static func arrived() -> some View { navigation { $0.phase = .arrived } }

    /// The Directions sheet over the destination list. `floor` is the destination's floor.
    static func directions(floor: Int) -> some View {
        GoToView()
            .sheet(isPresented: .constant(true)) {
                DestinationSheet(destination: place(floor == 1 ? "Ip pharmacy" : "Administrative office", floor)) {}
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
            .environment(app())
    }

    static func listening() -> some View {
        let voice = VoiceSearch()
        voice.phase = .listening
        voice.message = tr("Listening...")
        return GoToView().overlay(alignment: .bottom) { VoicePanel(voice: voice) }.environment(app())
    }
}

#Preview("01 Splash") { SplashView().environment(PreviewScreens.app()) }
#Preview("02 Language") { LanguageView().environment(PreviewScreens.app()) }
#Preview("03 Allow camera") { CameraAskCard(reason: tr("The camera is used to scan the QR code on the wall poster."), notNow: {}, allow: {}) }
#Preview("04 Scan guide") { GuideView().environment(PreviewScreens.app()) }
#Preview("05 Safety") { SafetyView().environment(PreviewScreens.app()) }
#Preview("06 Location found") { FoundView().environment(PreviewScreens.app()) }
#Preview("07 Choose destination") { GoToView().environment(PreviewScreens.app()) }
#Preview("08 Speak destination") { PreviewScreens.listening() }
#Preview("09 Directions, same floor") { PreviewScreens.directions(floor: 1) }
#Preview("10 Directions, other floor") { PreviewScreens.directions(floor: 2) }
#Preview("11 Navigation") { PreviewScreens.walking() }
#Preview("12 Lift pop-up") { PreviewScreens.levelChange("lift") }
#Preview("13 Stairs pop-up") { PreviewScreens.levelChange("stairs") }
#Preview("14 Destination reached") { PreviewScreens.arrived() }
#Preview("15 Location not found") { LocationNotFoundView {} }
#Preview("16 No internet") { ZStack { GuideView(); NoInternetCard() }.environment(PreviewScreens.app()) }
#Preview("17 Camera is off") { CameraOffView(backTitle: tr("Back")) {} }
#Preview("18 Device not compatible") { DeviceNotCompatibleCard {} }
#endif
