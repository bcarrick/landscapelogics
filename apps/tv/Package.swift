// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LandscapeLogicsTV",
    platforms: [.tvOS(.v18), .macOS(.v14)],
    products: [.library(name: "ShowroomCore", targets: ["ShowroomCore"])],
    targets: [
        .target(name: "ShowroomCore", path: "Sources/ShowroomCore"),
        .testTarget(name: "ShowroomCoreTests", dependencies: ["ShowroomCore"], path: "Tests/ShowroomCoreTests")
    ],
    swiftLanguageModes: [.v6]
)
