// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Diktat",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Runs Parakeet on the Neural Engine (Apache-2.0), pinned exactly. `traits: []` leaves out its text to
        // speech, speaker diarization and text normalization. Diktat only loads models from local files.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
    ],
    targets: [
        // whisper.cpp v1.9.5 (release b5454), prebuilt. Linked in-process so the models stay loaded between dictations.
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5454/whisper-b5454-xcframework.zip",
            checksum: "e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b"
        ),
        // Turns the NSExceptions AVAudioEngine raises into Swift errors (Swift can't catch them).
        .target(name: "DiktatObjC"),
        // All logic and UI. Kept separate from the executable so tests can import it.
        .target(
            name: "DiktatCore",
            dependencies: ["whisper", "DiktatObjC", .product(name: "FluidAudio", package: "FluidAudio")],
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
