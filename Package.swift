// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "BitPerfectCore",
    platforms: [
        .macOS(.v10_15)
    ],
    products: [
        .library(
            name: "BitPerfectCore",
            targets: ["BitPerfectCore"]
        ),
    ],
    targets: [
        .target(
            name: "BitPerfectCore",
            dependencies: [],
            swiftSettings: [
                .enableUpcomingFeature("BareSlashRegexLiterals")
            ]
        ),
        .testTarget(
            name: "BitPerfectCoreTests",
            dependencies: ["BitPerfectCore"]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
