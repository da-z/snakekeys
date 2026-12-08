// swift-tools-version:6.0
// Snakekeys: settings for Razer analog keyboards on Linux (per-key actuation, rapid trigger, snap tap, lighting).
// Built by ./build.sh, which also builds the Ooidget host the window runs on.
import Foundation
import PackageDescription

// The folder holding ooidget-swift, ooidget-native and ooidget-core: the submodules in libs/ by default.
let ooidget = ProcessInfo.processInfo.environment["OOIDGET_DIR"] ?? "../libs"

let package = Package(
    name: "SnakekeysApp",
    dependencies: [
        .package(name: "ooidget-swift", path: "\(ooidget)/ooidget-swift"),
        .package(name: "SnakekeysKit", path: "../SnakekeysKit"),
    ],
    targets: [
        .executableTarget(
            name: "snakekeys",
            dependencies: [
                .product(name: "OoidgetKit", package: "ooidget-swift"),
                .product(name: "SnakekeysKit", package: "SnakekeysKit"),
            ],
            path: "Sources/SnakekeysApp", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
