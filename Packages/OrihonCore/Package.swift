// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OrihonCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "OrihonCore", targets: ["OrihonCore"]),
    ],
    targets: [
        .target(name: "OrihonCore"),
        .testTarget(
            name: "OrihonCoreTests",
            dependencies: ["OrihonCore"],
            // WebP cannot be encoded with ImageIO, so its test image is a committed file.
            resources: [.copy("Fixtures")]
        ),
    ]
)
