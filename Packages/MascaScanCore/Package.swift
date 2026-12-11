// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MascaScanCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MascaScanCore", targets: ["MascaScanCore"]),
    ],
    targets: [
        .target(
            name: "MascaScanCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MascaScanCoreTests",
            dependencies: ["MascaScanCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
