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
        .executable(
            name: "BitPerfectCLI",
            targets: ["BitPerfectCLI"]
        ),
    ],
    targets: [
        .target(
            name: "CBitPerfectAtomics"
        ),
        .target(
            name: "BitPerfectCore",
            dependencies: ["CBitPerfectAtomics"],
            swiftSettings: [
                .enableUpcomingFeature("BareSlashRegexLiterals")
            ]
        ),
        .executableTarget(
            name: "BitPerfectCLI",
            dependencies: ["BitPerfectCore"]
        ),
        .testTarget(
            name: "BitPerfectCoreTests",
            dependencies: ["BitPerfectCore"]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
