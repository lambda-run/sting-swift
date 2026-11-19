// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "NemotronMemory", platforms: [.macOS(.v14)],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            revision: "653386fa4a8f7083ce669560b5bafd9ac54754a1", traits: ["Diarizer"])
    ],
    targets: [
        .executableTarget(
            name: "NemotronMemory",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: ".", exclude: ["README.md"], sources: ["Probe.swift"])
    ])
