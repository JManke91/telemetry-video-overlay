// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VideoOverlay",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        // Hinweis: Produktname == Targetname, damit er nicht mit dem
        // gleichnamigen Xcode-App-Target (Phase 7) kollidiert. Lokaler Lauf:
        // `swift run VideoOverlayApp`. Das auslieferbare .app baut Xcode.
        .executable(name: "VideoOverlayApp", targets: ["VideoOverlayApp"]),
        .library(name: "VideoOverlayCore", targets: ["VideoOverlayCore"])
    ],
    dependencies: [
        // Phase 0: werden in Phase 1 (Parsing) aktiv genutzt.
        // Werden separat resolved; bei Netzwerk-Problemen siehe docs/PLAN.md.
        .package(url: "https://github.com/vincentneo/CoreGPX.git", from: "0.9.0"),
        .package(url: "https://github.com/FitnessKit/FitDataProtocol.git", from: "2.1.0")
    ],
    targets: [
        // Testbare Kern-Library: Modelle, Parsing, Sync, Interpolation.
        .target(
            name: "VideoOverlayCore",
            dependencies: [
                .product(name: "CoreGPX", package: "CoreGPX"),
                .product(name: "FitDataProtocol", package: "FitDataProtocol")
            ]
        ),
        // SwiftUI-App (UI, Preview, Export). Hängt von der Core-Library ab.
        .executableTarget(
            name: "VideoOverlayApp",
            dependencies: ["VideoOverlayCore"]
        ),
        .testTarget(
            name: "VideoOverlayCoreTests",
            dependencies: ["VideoOverlayCore"],
            resources: [
                .copy("Fixtures")
            ]
        )
    ]
)
