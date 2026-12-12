// swift-tools-version: 6.2
import PackageDescription

// Isolated layout checks avoid building the host's process/runtime targets.
let package = Package(
    name: "StingMobileChecks",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Sting", path: "../..")],
    targets: [
        .testTarget(
            name: "StingMobileTests",
            dependencies: [
                .product(name: "StingProtocol", package: "Sting"),
                .product(name: "StingRender", package: "Sting"),
                .product(name: "StingLink", package: "Sting"),
                .product(name: "StingRuntime", package: "Sting"),
            ], path: "Tests")
    ]
)
