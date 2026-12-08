// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CarLifeKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "CarLifeKit", targets: ["CarLifeKit"]),
    ],
    targets: [
        .target(
            name: "CarLifeKit",
            path: "Sources/CarLifeKit",
            linkerSettings: [.linkedFramework("VideoToolbox"), .linkedFramework("CoreMedia")]
        ),
        .testTarget(
            name: "CarLifeKitTests",
            dependencies: ["CarLifeKit"],
            path: "Tests/CarLifeKitTests"
        ),
    ]
)
