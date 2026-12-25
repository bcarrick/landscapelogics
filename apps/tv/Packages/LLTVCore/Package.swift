// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LLTVCore",
    platforms: [
        .tvOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "LLTVCore",
            targets: ["LLTVCore"]
        ),
    ],
    targets: [
        .target(
            name: "LLTVCore",
            path: "Sources/LLTVCore"
        ),
        .testTarget(
            name: "LLTVCoreTests",
            dependencies: ["LLTVCore"],
            path: "Tests/LLTVCoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
