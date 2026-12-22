import SwiftUI

@main
struct WaypinApp: App {
    @State private var model = AppModel()

    init() { Diagnostics.start() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Poster links open the full app once it is installed (App Clip experience URL).
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url: url) }
                }
                .onOpenURL { model.open(url: $0) }
        }
    }
}
