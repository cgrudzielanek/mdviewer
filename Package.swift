// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MDViewer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MDViewer", path: "Sources/MDViewer")
    ]
)
