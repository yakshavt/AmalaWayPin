import SwiftUI

/// The App Clip: opened from a QR poster (https://waypin.immersiveskillsacademy.com/go/?at=&b=&f=).
@main
struct WaypinClipApp: App {
    @State private var model = AppModel()

    init() { Diagnostics.start() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url: url) }
                }
        }
    }
}
