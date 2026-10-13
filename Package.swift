// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Diktat",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Diktat",
            path: "Sources/Diktat",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
