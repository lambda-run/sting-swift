// swift-tools-version: 6.2
import PackageDescription

// MARK: - Shared runtime

// Apple platforms use their system crypto implementation; Linux uses swift-crypto.
let crypto: Target.Dependency = .product(
    name: "Crypto",
    package: "swift-crypto",
    condition: .when(platforms: [.linux])
)

var packageDependencies: [Package.Dependency] = [
    .package(
        url: "https://github.com/apple/swift-crypto.git",
        exact: "5.1.1"
    ),
]

var products: [Product] = [
    .executable(name: "stingd", targets: ["StingDaemon"]),
    .library(name: "StingProtocol", targets: ["StingProtocol"]),
    .library(name: "StingRuntime", targets: ["StingRuntime"]),
]

var targets: [Target] = [
    .target(
        name: "StingProtocol",
        path: "impl/swift/Sources/StingProtocol"
    ),
    .target(
        name: "StingProviders",
        dependencies: ["StingProtocol", crypto],
        path: "impl/swift/Sources/StingProviders"
    ),
    .target(
        name: "StingRuntime",
        dependencies: ["StingProtocol", "StingProviders", crypto],
        path: "impl/swift/Sources/StingRuntime"
    ),
    .executableTarget(
        name: "StingDaemon",
        dependencies: ["StingProtocol", "StingRuntime", "StingProviders"],
        path: "impl/swift/Sources/StingDaemon"
    ),
    .testTarget(
        name: "StingDaemonTests",
        dependencies: ["StingProtocol", "StingRuntime", "StingProviders"],
        path: "impl/swift/Tests/StingDaemonTests"
    ),
]

// MARK: - macOS-host additions

// This condition checks the host evaluating the manifest, not the destination.
// Linux hosts include only the shared runtime and its tests. macOS hosts also
// include the desktop, audio tools, and catalogs below. For Linux cross-builds
// from macOS, select --product stingd to avoid building the desktop targets.
#if os(macOS)
    // Only the targets in this block consume OneShotUI products.
    packageDependencies.append(.package(path: "Packages/OneShotUI"))
    packageDependencies.append(
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            revision: "653386fa4a8f7083ce669560b5bafd9ac54754a1",
            traits: ["Diarizer"]
        )
    )

    products += [
        .library(name: "StingRender", targets: ["StingRender"]),
        .executable(name: "OneShotUICatalog", targets: ["OneShotUICatalog"]),
        .executable(name: "OneShotUICatalogHeadless", targets: ["OneShotUICatalogHeadless"]),
        .library(name: "StingLink", targets: ["StingLink"]),
        .executable(name: "sting-transcribe", targets: ["StingTranscribe"]),
        .executable(name: "sting-diarize", targets: ["StingDiarize"]),
        .executable(name: "Sting", targets: ["StingDesktop"]),
    ]

    targets += [
        // Audio protocols, bridges, and command-line tools
        .target(
            name: "StingMicrophoneProtocol",
            path: "impl/swift/Sources/StingMicrophoneProtocol"
        ),
        .target(
            name: "StingAudioBridge",
            dependencies: ["StingMicrophoneProtocol"],
            path: "impl/swift/Sources/StingAudioBridge"
        ),
        .target(
            name: "StingSpeech",
            dependencies: ["StingMicrophoneProtocol", "StingProtocol"],
            path: "impl/swift/Sources/StingSpeech"
        ),
        .executableTarget(
            name: "StingTranscribe",
            dependencies: ["StingSpeech"],
            path: "impl/swift/Sources/StingTranscribe"
        ),
        .executableTarget(
            name: "StingDiarize",
            dependencies: [
                "StingSpeech",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "impl/swift/Sources/StingDiarize"
        ),
        // Linking and desktop rendering
        .target(
            name: "StingLink",
            dependencies: [
                "StingProtocol",
                "StingProviders",
                .product(name: "CryptoExtras", package: "swift-crypto"),
            ],
            path: "impl/swift/Sources/StingLink"
        ),
        .target(
            name: "StingRender",
            dependencies: [
                "StingProtocol",
                .product(name: "OneShotUI", package: "OneShotUI"),
            ],
            path: "impl/swift/Sources/StingRender"
        ),
        .target(
            name: "StingAppKit",
            dependencies: [
                "StingProtocol",
                "StingProviders",
                "StingRender",
                .product(name: "OneShotUI", package: "OneShotUI"),
                .product(name: "OneShotUIAppKit", package: "OneShotUI"),
                .product(name: "OneShotUIMetal", package: "OneShotUI"),
            ],
            path: "impl/swift/Sources/StingAppKit"
        ),
        // UI catalogs
        .target(
            name: "OneShotUICatalogSupport",
            dependencies: [
                "StingRender",
                "StingProtocol",
                .product(name: "OneShotUI", package: "OneShotUI"),
            ],
            path: "impl/swift/Examples/OneShotUICatalogSupport"
        ),
        .executableTarget(
            name: "OneShotUICatalog",
            dependencies: [
                "StingAppKit",
                "StingRender",
                "StingProtocol",
                "OneShotUICatalogSupport",
                .product(name: "OneShotUI", package: "OneShotUI"),
                .product(name: "OneShotUIAppKit", package: "OneShotUI"),
                .product(name: "OneShotUIMetal", package: "OneShotUI"),
            ],
            path: "impl/swift/Examples/OneShotUICatalog"
        ),
        .executableTarget(
            name: "OneShotUICatalogHeadless",
            dependencies: [
                "StingRender",
                "StingProtocol",
                "OneShotUICatalogSupport",
                .product(name: "OneShotUI", package: "OneShotUI"),
                .product(name: "OneShotUIMetal", package: "OneShotUI"),
            ],
            path: "impl/swift/Examples/OneShotUICatalogHeadless"
        ),
        // Desktop application
        .executableTarget(
            name: "StingDesktop",
            dependencies: [
                "StingProtocol",
                "StingRuntime",
                "StingProviders",
                "StingRender",
                "StingSpeech",
                "StingLink",
                "StingAudioBridge",
                "StingAppKit",
                .product(name: "OneShotUI", package: "OneShotUI"),
                .product(name: "OneShotUIAppKit", package: "OneShotUI"),
                .product(name: "OneShotUIMetal", package: "OneShotUI"),
            ],
            path: "impl/swift/Sources/StingDesktop"
        ),
        // macOS tests
        .testTarget(
            name: "OneShotUICatalogTests",
            dependencies: [
                "StingProtocol",
                "StingRuntime",
                "StingProviders",
                "StingRender",
                "StingSpeech",
                "OneShotUICatalogSupport",
            ],
            path: "impl/swift/Examples/OneShotUICatalogTests"
        ),
        .testTarget(
            name: "StingAppKitTests",
            dependencies: ["StingAppKit", "StingRender"],
            path: "impl/swift/Tests/StingAppKitTests"
        ),
        .testTarget(
            name: "StingTests",
            dependencies: [
                "StingProtocol",
                "StingRuntime",
                "StingProviders",
                "StingRender",
                "StingSpeech",
                "StingAppKit",
            ],
            path: "impl/swift/Tests/StingTests"
        ),
    ]
#endif

// MARK: - Package

let package = Package(
    name: "Sting",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    dependencies: packageDependencies,
    targets: targets
)
