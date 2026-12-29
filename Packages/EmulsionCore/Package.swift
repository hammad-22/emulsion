// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EmulsionCore",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "EmulsionCore", targets: ["EmulsionCore"]),
        .library(name: "EmulsionFixtures", targets: ["EmulsionFixtures"]),
        .executable(name: "emulsion-fit", targets: ["emulsion-fit"]),
        .executable(name: "emulsion-measure", targets: ["emulsion-measure"]),
        .executable(name: "emulsion-looks", targets: ["emulsion-looks"]),
    ],
    targets: [
        .target(name: "EmulsionCore", resources: [.process("Resources")]),
        .target(name: "EmulsionFixtures"),
        // Offline stock fitting; not a library product, so datasheet data never reaches an app.
        .target(
            name: "EmulsionFit", dependencies: ["EmulsionCore"],
            resources: [.copy("Resources/StockData"), .copy("Resources/standards-manifest.json")]),
        .executableTarget(name: "emulsion-fit", dependencies: ["EmulsionFit"]),
        // Offline scan-vs-render measurement tool (MOV-175); not a library product.
        .target(name: "EmulsionMeasure"),
        .executableTarget(name: "emulsion-measure", dependencies: ["EmulsionMeasure"]),
        // Offline: writes the looks as LUT packages for grading applications (MOV-46); not a library product.
        .target(name: "EmulsionLooks", dependencies: ["EmulsionCore"]),
        .executableTarget(name: "emulsion-looks", dependencies: ["EmulsionCore", "EmulsionLooks"]),
        .testTarget(
            name: "EmulsionCoreTests", dependencies: ["EmulsionCore", "EmulsionFixtures", "EmulsionLooks"],
            resources: [.copy("References"), .copy("Goldens"), .copy("Scenes")]),
        .testTarget(name: "EmulsionFitTests", dependencies: ["EmulsionFit", "EmulsionCore", "EmulsionFixtures"]),
        .testTarget(name: "EmulsionMeasureTests", dependencies: ["EmulsionMeasure"]),
    ],
    swiftLanguageModes: [.v6]
)
