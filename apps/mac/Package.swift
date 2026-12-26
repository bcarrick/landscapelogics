// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LandscapeLogicsNative",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "LandscapeLogics", targets: ["LandscapeLogicsApp"]),
        .executable(name: "landscapelogics-mcp", targets: ["LandscapeLogicsConnector"]),
        .executable(name: "landscapelogics-snapshot", targets: ["LandscapeLogicsSnapshot"]),
        .library(name: "LandscapeLogicsCore", targets: ["LandscapeLogicsCore"]),
    ],
    targets: [
        .target(name: "LandscapeLogicsCore", resources: [.copy("Resources")]),
        .executableTarget(name: "LandscapeLogicsApp", dependencies: ["LandscapeLogicsCore"]),
        .executableTarget(name: "LandscapeLogicsConnector"),
        .executableTarget(name: "LandscapeLogicsSnapshot", dependencies: ["LandscapeLogicsCore"]),
        .testTarget(name: "LandscapeLogicsCoreTests", dependencies: ["LandscapeLogicsCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
