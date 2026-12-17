// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LiloPluginKit",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(name: "PluginCore", targets: ["PluginCore"]),
        .library(name: "TestingSupport", targets: ["TestingSupport"]),
        .executable(name: "lilo-plugin", targets: ["PluginTool"])
    ],
    dependencies: [
        // SHA256 for the installer checksum on Linux, where CryptoKit does not exist; macOS uses
        // CryptoKit and never compiles the dependency.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "4.3.0"),
        // Flat spec validation for notch panels; Foundation-only and Linux-compatible.
        .package(url: "https://github.com/vercel-labs/json-render", exact: "0.23.2")
    ],
    targets: [
        // Foundation only: no AppKit, no WebKit, so `swift test` here runs headless on a Mac or a VPS.
        .target(name: "PluginCore", dependencies: [
            .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            .product(name: "JSONRenderCore", package: "json-render")
        ]),
        .executableTarget(name: "PluginTool", dependencies: ["PluginCore"]),
        .target(name: "TestingSupport", dependencies: ["PluginCore"]),
        .testTarget(name: "PluginCoreTests", dependencies: ["PluginCore", "TestingSupport"], path: "Tests/PluginCoreTests")
    ]
)
