// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SiroMap",
    platforms: [
        .iOS(.v15),
        .macOS(.v11)
    ],
    products: [
        .library(
            name: "SiroMap",
            targets: ["SiroMap"]),
    ],
    targets: [
        // Siro's MapLibre fork (3D terrain), hosted as a GitHub release asset.
        // Update url and checksum together when the xcframework changes.
        .binaryTarget(
            name: "MapLibre",
            url: "https://github.com/Hamza-Ayed/siro_map_ios/releases/download/siro-engine-ios-xcframework-v1/MapLibre-siro.xcframework.zip",
            checksum: "b5812e31e4ce5828da0f354322779c35c0594d15a085e0bce7b166313e848b36"
        ),
        .target(
            name: "SiroMap",
            dependencies: ["MapLibre"],
            path: "Sources/SiroMap",
            resources: [.copy("Resources/audio")]
        ),
        .testTarget(
            name: "SiroMapTests",
            dependencies: ["SiroMap"],
            path: "Tests/SiroMapTests"
        )
    ]
)
