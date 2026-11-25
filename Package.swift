// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LyricsBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LyricsCore"),
        .executableTarget(name: "LyricsBar", dependencies: ["LyricsCore"]),
        .testTarget(name: "LyricsCoreTests", dependencies: ["LyricsCore"]),
    ]
)
