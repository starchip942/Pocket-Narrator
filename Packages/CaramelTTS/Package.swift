// swift-tools-version: 5.10
// Caramel 2 (naklecha/caramel-2 by Cloudy, Apache-2.0) on MLX: our own Swift port of the published Python code.
// Runs on Apple GPUs; also builds on Linux (CPU), where it can be tested without a Mac.
import PackageDescription

let package = Package(
    name: "CaramelTTS",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CaramelTTS", targets: ["CaramelTTS"])],
    dependencies: [
        .package(path: "../TTSCore"),
        // The same version speech-swift resolves to, so the app has one MLX.
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.31.4")),
    ],
    targets: [
        .target(name: "CaramelTTS", dependencies: ["TTSCore", .product(name: "MLX", package: "mlx-swift")]),
    ]
)
