// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrewMan",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BrewMan", targets: ["BrewMan"]),
    ],
    targets: [
        // Model, parser and brew runner. No UI, so it is easy to test.
        .target(name: "BrewManCore"),
        // SwiftUI app.
        .executableTarget(
            name: "BrewMan",
            dependencies: ["BrewManCore"]
        ),
        .testTarget(
            name: "BrewManCoreTests",
            dependencies: ["BrewManCore"]
        ),
    ]
)
