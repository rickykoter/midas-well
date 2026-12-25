// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "midas-well",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "midas", path: "Sources/midas")
    ]
)
