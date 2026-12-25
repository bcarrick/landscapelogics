// swift-tools-version: 6.0
import PackageDescription

// Copied one by one to the bundle's root: tvOS bundles can't be signed with a folder named Resources inside.
let coreResources: [Resource] = ["plants.json", "items.json", "materials.json", "wall-presets.json", "web-interop.js",
                                 "lidar_analyze.py", "path_trace.py", "capture", "blender"].map { .copy("Resources/\($0)") }

let package = Package(
    name: "GroundworkNative",
    platforms: [.macOS(.v15), .tvOS(.v18)],
    products: [
        .executable(name: "LandscapeLogics", targets: ["GroundworkApp"]),
        .executable(name: "landscapelogics-mcp", targets: ["GroundworkConnector"]),
        .executable(name: "landscapelogics-snapshot", targets: ["GroundworkSnapshot"]),
        .library(name: "GroundworkCore", targets: ["GroundworkCore"]),
    ],
    targets: [
        .target(name: "GroundworkCore", resources: coreResources),
        .executableTarget(name: "GroundworkApp", dependencies: ["GroundworkCore"]),
        .executableTarget(name: "GroundworkConnector"),
        .executableTarget(name: "GroundworkSnapshot", dependencies: ["GroundworkCore"]),
        .testTarget(name: "GroundworkCoreTests", dependencies: ["GroundworkCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
