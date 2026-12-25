// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LandscapeLogicsTV",
    platforms: [.tvOS(.v18)],
    products: [
        .library(name: "ShowroomScene", targets: ["ShowroomScene"]),
        .library(name: "ShowroomKit", targets: ["ShowroomKit"]),
    ],
    dependencies: [.package(name: "GroundworkNative", path: "../../mac")],
    targets: [
        // The Mac app's scene builders on SceneKit. Copied code, so it keeps the Mac's Swift 5 mode.
        .target(name: "ShowroomScene", dependencies: [.product(name: "GroundworkCore", package: "GroundworkNative")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        // Everything without a screen: sign-in, the live studio store, proposals, briefs, the AI designer, images.
        .target(name: "ShowroomKit", dependencies: ["ShowroomScene", .product(name: "GroundworkCore", package: "GroundworkNative")]),
        .testTarget(name: "ShowroomSceneTests", dependencies: ["ShowroomScene"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ],
    swiftLanguageModes: [.v6]
)
