// swift-tools-version: 5.10
// TTSCore: the app's pure-Swift logic (no UI, no Core ML).
// It builds and tests on macOS, Linux and Windows: `swift test` inside this folder.
import PackageDescription

let package = Package(
    name: "TTSCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TTSCore", targets: ["TTSCore"]),
    ],
    targets: [
        .target(name: "TTSCore"),
        .testTarget(name: "TTSCoreTests", dependencies: ["TTSCore"]),
    ]
)
