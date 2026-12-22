// swift-tools-version:5.9
import PackageDescription

// Shared code for the Waypin iPhone app and its App Clip: poster links, the navigation API,
// and (later) pose maths ported from webxr/src and checked against sdk/unity/tests/golden.
let package = Package(
    name: "WaypinKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "WaypinKit", targets: ["WaypinKit"])],
    targets: [
        .target(name: "WaypinKit", resources: [.copy("Resources/voice.json"), .copy("Resources/ui-strings.json")]),
        .testTarget(name: "WaypinKitTests", dependencies: ["WaypinKit"],
                    resources: [.copy("Resources/golden.json")]),
    ]
)
