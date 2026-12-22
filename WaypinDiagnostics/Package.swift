// swift-tools-version:5.9
import PackageDescription

// Shared diagnostics for the native iPhone/iPad apps (ios, ios-aster, ios-rajagiri, ios-arwalk,
// ios-walkrec): a log buffer, the last localize summaries, a redacted zip bundle, a "Share logs"
// sheet and "Report an issue" (support ticket). No third-party code. Test builds only: the apps
// show the entry points under `#if DEBUG`.
let package = Package(
    name: "WaypinDiagnostics",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "WaypinDiagnostics", targets: ["WaypinDiagnostics"])],
    targets: [
        .target(name: "WaypinDiagnostics"),
        .testTarget(name: "WaypinDiagnosticsTests", dependencies: ["WaypinDiagnostics"]),
    ]
)
