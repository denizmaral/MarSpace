// swift-tools-version: 6.2

import CompilerPluginSupport
import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let package = Package(
    name: "AeroSpacePackage",
    // The oldest macOS that MarSpace runs on, also for the CLI. Set in generate.sh
    platforms: [.macOS(.v26)], // #MACOS_MIN_DEPLOYMENT_TARGET
    // Products define the executables and libraries a package produces, making them visible to other packages.
    products: [
        .executable(name: "marspace", targets: ["Cli"]),
        // Don't use this build for release, use xcode instead
        .executable(name: "AeroSpaceApp", targets: ["AeroSpaceApp"]),
        // We only need to expose this as a product for xcode
        .library(name: "AppBundle", targets: ["AppBundle"]),
    ],
    dependencies: [
        .package(url: "https://github.com/InerziaSoft/ISSoundAdditions.git", exact: "2.0.1"),
        .package(url: "https://github.com/apple/swift-collections.git", exact: "1.6.0", traits: ["UnstableHashedContainers"]),
        .package(url: "https://github.com/soffes/HotKey.git", exact: "0.2.1"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
    ],
    // Targets are the basic building blocks of a package, defining a module or a test suite.
    // Targets can depend on other targets in this package and products from dependencies.
    targets: [
        // Exposes the private _AXUIElementGetWindow function to swift
        .target(
            name: "PrivateApi",
            path: "Sources/PrivateApi",
            publicHeadersPath: "include",
        ),
        .macro(
            name: "Macros",
            dependencies: [
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            ],
        ),
        .target(
            name: "Common",
            dependencies: [
                .product(name: "OrderedCollections", package: "swift-collections"),
                .target(name: "Macros"),
            ],
            swiftSettings: swiftSettings,
        ),
        // The MCP server for AI agents: marspace mcp
        .target(
            name: "Mcp",
            dependencies: [
                .target(name: "Common"),
            ],
            swiftSettings: swiftSettings,
        ),
        // What the app and the release tool both know about releases
        .target(
            name: "AppUpdate",
            dependencies: [
                .target(name: "Common"),
            ],
            swiftSettings: swiftSettings,
        ),
        // Builds and publishes the releases: swift run -c release ReleaseTool
        .executableTarget(
            name: "ReleaseTool",
            dependencies: [
                .target(name: "AppUpdate"),
                .target(name: "Common"),
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "AppBundle",
            dependencies: [
                .product(name: "BasicContainers", package: "swift-collections"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                .product(name: "HotKey", package: "HotKey"),
                .product(name: "ISSoundAdditions", package: "ISSoundAdditions"),
                .target(name: "AppUpdate"),
                .target(name: "Common"),
                .target(name: "Macros"),
                .target(name: "PrivateApi"),
            ],
            swiftSettings: swiftSettings,
        ),
        .executableTarget(
            name: "AeroSpaceApp",
            dependencies: [
                .target(name: "AppBundle"),
                .target(name: "Macros"),
            ],
            swiftSettings: swiftSettings,
        ),
        .executableTarget(
            name: "Cli",
            dependencies: [
                .target(name: "Common"),
                .target(name: "Macros"),
                .target(name: "Mcp"),
            ],
            swiftSettings: swiftSettings,
        ),
        .testTarget(
            name: "ReleaseToolTests",
            dependencies: [
                .target(name: "AppUpdate"),
                .target(name: "Common"),
                .target(name: "ReleaseTool"),
            ],
            path: "Sources/ReleaseToolTests",
            swiftSettings: swiftSettings,
        ),
        // For ./test-mcp.sh, no part of the app
        .executableTarget(
            name: "McpTestHost",
            dependencies: [
                .target(name: "Common"),
                .target(name: "Mcp"),
            ],
            swiftSettings: swiftSettings,
        ),
        .testTarget(
            name: "McpTests",
            dependencies: [
                .target(name: "Common"),
                .target(name: "Mcp"),
            ],
            path: "Sources/McpTests",
            swiftSettings: swiftSettings,
        ),
        .testTarget(
            name: "AppBundleTests",
            dependencies: [
                .target(name: "AeroSpaceApp"), // CrashWatchTest starts it for one job
                .target(name: "AppBundle"),
                .target(name: "Macros"),
            ],
            swiftSettings: swiftSettings,
        ),
    ],
)
