// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrisaCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "BrisaCore", targets: ["BrisaCore"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "FileProbe"),
        .target(name: "BrisaCore", dependencies: ["CSQLite", "FileProbe"]),
        .testTarget(name: "BrisaCoreTests", dependencies: ["BrisaCore"])
    ]
)
