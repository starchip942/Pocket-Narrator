// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "importlab",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/TTSCore")],
    targets: [.executableTarget(name: "importlab", dependencies: ["TTSCore"])]
)
