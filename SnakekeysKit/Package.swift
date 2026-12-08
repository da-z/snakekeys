// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnakekeysKit",
    products: [
        .library(name: "SnakekeysKit", targets: ["SnakekeysKit"]),
        .executable(name: "snakekeysctl", targets: ["snakekeysctl"]),
    ],
    targets: [
        .target(name: "SnakekeysKit"),
        .executableTarget(name: "snakekeysctl", dependencies: ["SnakekeysKit"]),
        .testTarget(name: "SnakekeysKitTests", dependencies: ["SnakekeysKit"]),
    ]
)
