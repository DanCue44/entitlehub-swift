// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EntitleHub",
    platforms: [
        .iOS(.v15),      // StoreKit 2 requires iOS 15+
        .macOS(.v12),
        .tvOS(.v15),
        .watchOS(.v8),
    ],
    products: [
        .library(name: "EntitleHub", targets: ["EntitleHub"]),
    ],
    targets: [
        .target(
            name: "EntitleHub",
            swiftSettings: [.swiftLanguageMode(.v5)],
        ),
        .testTarget(
            name: "EntitleHubTests",
            dependencies: ["EntitleHub"],
            swiftSettings: [.swiftLanguageMode(.v5)],
        ),
    ],
)
