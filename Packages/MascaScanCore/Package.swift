// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MascaScanCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MascaScanCore", targets: ["MascaScanCore"]),
        // Strumento diagnostico da riga di comando per le prove sul Mac di Andrea.
        .executable(name: "mascascan-diag", targets: ["mascascan-diag"]),
    ],
    targets: [
        .target(
            name: "MascaScanCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "mascascan-diag",
            dependencies: ["MascaScanCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MascaScanDiagTests",
            dependencies: ["mascascan-diag", "MascaScanCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MascaScanCoreTests",
            dependencies: ["MascaScanCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
