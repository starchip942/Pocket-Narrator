// swift-tools-version: 5.10
// Runs the app's LavaSR upscaler and mastering on WAV files from the command line (used by scripts/make_samples.py). Not part of the app.
import PackageDescription

let package = Package(
    name: "upscale",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/TTSCore")],
    targets: [.executableTarget(name: "upscale", dependencies: ["TTSCore"])]
)
