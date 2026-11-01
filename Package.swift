// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Paneshift",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Paneshift", path: "Sources/Paneshift")
    ]
)
