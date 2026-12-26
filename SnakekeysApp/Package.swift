// swift-tools-version:6.0
// Snakekeys: settings for Razer analog keyboards on Linux (per-key actuation, rapid trigger, snap tap, lighting).
// Built by ./build.sh, which also builds the Ooidget host the window runs on.
import Foundation
import PackageDescription

// Freewing's checkout: sibling ../../freewing by default (override with FREEWING_DIR).
let freewingPath = ProcessInfo.processInfo.environment["FREEWING_DIR"] ?? "../../freewing"

let package = Package(
    name: "SnakekeysApp",
    dependencies: [
        .package(name: "freewing", path: freewingPath),
        .package(name: "SnakekeysKit", path: "../SnakekeysKit"),
    ],
    targets: [
        .executableTarget(
            name: "snakekeys",
            dependencies: [
                .product(name: "FreewingKit", package: "freewing"),
                .product(name: "SnakekeysKit", package: "SnakekeysKit"),
            ],
            path: "Sources/SnakekeysApp", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
