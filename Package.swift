// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudeWatcher",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ClaudeWatcher",
            path: "Sources/ClaudeWatcher"
        )
    ]
)
