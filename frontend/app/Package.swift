// swift-tools-version:6.0
// afterimg (target StoryEngine): the Mac app. Build + install with ./build_app.sh --install
import PackageDescription

let package = Package(
    name: "StoryEngine",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "StoryEngine", path: "Sources/StoryEngine")
    ],
    swiftLanguageModes: [.v5]
)
