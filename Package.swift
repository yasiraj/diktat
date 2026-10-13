// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Diktat",
    platforms: [.macOS("26.0")],
    targets: [
        // All logic and UI. Kept separate from the executable so tests can import it.
        .target(
            name: "DiktatCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Thin entry point; the product name stays `Diktat` (build-app.sh copies .build/release/Diktat).
        .executableTarget(
            name: "Diktat",
            dependencies: ["DiktatCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Accuracy and latency benchmark over a labelled corpus (see README). Not run by `swift test`.
        .executableTarget(
            name: "DiktatBench",
            dependencies: ["DiktatCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "DiktatTests",
            dependencies: ["DiktatCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
