// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EmulsionKit",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "EmulsionKit", targets: ["EmulsionKit"]),
        .library(name: "EmulsionLab", targets: ["EmulsionLab"]),
    ],
    dependencies: [
        .package(path: "../EmulsionCore")
    ],
    targets: [
        .target(name: "EmulsionKit", dependencies: ["EmulsionCore"], resources: [.copy("Resources/Samples")]),
        /// The internal lab build's models (MOV-179); only the lab build links it.
        .target(name: "EmulsionLab", dependencies: ["EmulsionKit", "EmulsionCore"]),
        .testTarget(
            name: "EmulsionKitTests",
            dependencies: ["EmulsionKit", "EmulsionLab", .product(name: "EmulsionFixtures", package: "EmulsionCore")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
