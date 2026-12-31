// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Skerry",
    platforms: [.macOS("14.4")],
    targets: [.executableTarget(name: "Skerry", path: "Sources/Skerry")]
)
