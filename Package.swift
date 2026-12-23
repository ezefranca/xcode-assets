// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "xcode-assets",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "xcode-assets", targets: ["xcode-assets"]),
        .library(name: "XcodeAssetsCore", targets: ["XcodeAssetsCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0")
    ],
    targets: [
        .target(name: "XcodeAssetsCore"),
        .executableTarget(
            name: "xcode-assets",
            dependencies: [
                "XcodeAssetsCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(name: "XcodeAssetsCoreTests", dependencies: ["XcodeAssetsCore"]),
        .testTarget(name: "CommandTests", dependencies: ["xcode-assets"]),
    ]
)
