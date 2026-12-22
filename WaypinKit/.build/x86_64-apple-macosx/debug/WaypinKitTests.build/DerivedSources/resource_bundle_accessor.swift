import Foundation

extension Foundation.Bundle {
    static nonisolated let module: Bundle = {
        let mainPath = Bundle.main.bundleURL.appendingPathComponent("WaypinKit_WaypinKitTests.bundle").path
        let buildPath = "/Users/admin/Desktop/Rust-e57-extractor/.claude/worktrees/ios-qr-scan/ios/WaypinKit/.build/x86_64-apple-macosx/debug/WaypinKit_WaypinKitTests.bundle"

        let preferredBundle = Bundle(path: mainPath)

        guard let bundle = preferredBundle ?? Bundle(path: buildPath) else {
            // Users can write a function called fatalError themselves, we should be resilient against that.
            Swift.fatalError("could not load resource bundle: from \(mainPath) or \(buildPath)")
        }

        return bundle
    }()
}