// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ZeroKit",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "ZeroKitCore", targets: ["ZeroKitCore"]),
        .library(name: "ZeroKitIOS", targets: ["ZeroKitIOS"])
    ],
    targets: [
        .target(name: "ZeroKitCore"),
        .target(name: "ZeroKitIOS", dependencies: ["ZeroKitCore"])
    ]
)
