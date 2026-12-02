// swift-tools-version: 6.0
// Porthole — screen sharing + terminal for your Macs over Tailscale or Tailcat.
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
    name: "Porthole",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PortholeCore", targets: ["PortholeCore"]),
        .library(name: "PortholeHostKit", targets: ["PortholeHostKit"]),
        .executable(name: "porthole-host", targets: ["PortholeHost"]),
    ],
    dependencies: [
        // Built by scripts/bootstrap.sh (pinned commit; see that script).
        .package(path: "vendor/tailcat/swift"),
    ],
    targets: [
        .target(
            name: "PortholeCore",
            dependencies: [.product(name: "TailcatKit", package: "swift")]
        ),
        // Mac host engine, shared by the menu bar app (Apps/PortholeMac) and the CLI.
        .target(
            name: "PortholeHostKit",
            dependencies: ["PortholeCore"]
        ),
        .executableTarget(
            name: "PortholeHost",
            dependencies: ["PortholeHostKit"]
        ),
        .testTarget(name: "PortholeCoreTests", dependencies: ["PortholeCore"]),
        .testTarget(name: "PortholeHostKitTests", dependencies: ["PortholeHostKit"]),
    ],
    // Swift 5 mode for the spike; move to Swift 6 strict concurrency in the MVP.
    swiftLanguageModes: [.v5]
)
