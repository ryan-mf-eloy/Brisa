// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrisaCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "BrisaCore", targets: ["BrisaCore"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "FileProbe"),
        // Reading a whole disk byte by byte needs an optimized build, also when the app opens from Xcode in Debug.
        .target(
            name: "BrisaCore", dependencies: ["CSQLite", "FileProbe"],
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "BrisaCoreTests", dependencies: ["BrisaCore"])
    ]
)
