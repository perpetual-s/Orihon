// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OrihonVault",
    // LAContext.domainState, which the biometric key store reads, needs iOS 18 / macOS 15.
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OrihonVault", targets: ["OrihonVault"]),
    ],
    targets: [
        .target(name: "OrihonVault"),
        .testTarget(name: "OrihonVaultTests", dependencies: ["OrihonVault"]),
    ]
)
