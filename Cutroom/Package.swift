// swift-tools-version:6.0
// Cutroom: a small macOS editor on top of the video scripts in ../07_scripts.
// Build: `swift build` (or `xcodebuild -scheme Cutroom -destination 'platform=macOS' build`); make the .app: ./bundle.sh
import PackageDescription

let package = Package(
    name: "Cutroom",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Cutroom",
            path: "Sources/Cutroom",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
