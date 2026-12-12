// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ProvisionKit",
    platforms: [
        .macOS(.v13),
        .iOS(.v16)
    ],
    products: [
        .library(name: "ProvisionKit", targets: ["ProvisionKit"]),
        .executable(name: "provisionlint", targets: ["provisionlint"])
    ],
    targets: [
        .target(name: "ProvisionKit"),
        .executableTarget(name: "provisionlint", dependencies: ["ProvisionKit"]),
        .testTarget(name: "ProvisionKitTests", dependencies: ["ProvisionKit"])
    ]
)
