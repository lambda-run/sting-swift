// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sting", platforms: [.macOS(.v14)],
    products: [
        .executable(name: "sting-transcribe", targets: ["StingTranscribe"]),
        .executable(name: "Sting", targets: ["StingDesktop"]),
        .executable(name: "stingd", targets: ["StingDaemon"]),
        .library(name: "StingProtocol", targets: ["StingProtocol"])
    ],
    targets: [
        .target(name: "StingSpeech", path: "impl/swift/Sources/StingSpeech"),
        .executableTarget(name: "StingTranscribe", dependencies: ["StingSpeech"], path: "impl/swift/Sources/StingTranscribe"),
        .target(name: "StingProtocol", path: "impl/swift/Sources/StingProtocol"),
        .target(name: "StingProviders", dependencies: ["StingProtocol"], path: "impl/swift/Sources/StingProviders"),
        .target(name: "StingRuntime", dependencies: ["StingProtocol", "StingProviders"], path: "impl/swift/Sources/StingRuntime"),
        .target(name: "StingRender", dependencies: ["StingProtocol"], path: "impl/swift/Sources/StingRender"),
        .executableTarget(name: "StingDesktop", dependencies: ["StingProtocol", "StingRuntime", "StingProviders", "StingRender", "StingSpeech"], path: "impl/swift/Sources/StingDesktop"),
        .executableTarget(name: "StingDaemon", dependencies: ["StingProtocol", "StingRuntime"], path: "impl/swift/Sources/StingDaemon"),
        .testTarget(name: "StingTests", dependencies: ["StingProtocol", "StingRuntime", "StingProviders", "StingRender", "StingSpeech"], path: "impl/swift/Tests/StingTests")
    ]
)
