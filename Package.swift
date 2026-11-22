// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lark",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Lark", path: "Sources/Lark")
    ]
)
