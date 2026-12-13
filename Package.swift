// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LavaStudio",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LavaStudio", targets: ["LavaStudio"])],
    targets: [
        .executableTarget(name: "LavaStudio", path: "Sources/LavaStudio"),
        .testTarget(name: "LavaStudioTests", dependencies: ["LavaStudio"], path: "Tests/LavaStudioTests")
    ]
)
