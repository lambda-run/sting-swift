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
    // scripts/prepare-ui.sh pins the same public revision for SwiftPM, Xcode and the catalog.
    packageDependencies.append(.package(path: "Packages/oneshot-ui-swift"))
    packageDependencies.append(
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            revision: "653386fa4a8f7083ce669560b5bafd9ac54754a1",
            traits: ["Diarizer"]
        )
    )

    let ui = Target.Dependency.product(name: "OneShotUI", package: "oneshot-ui-swift")
    let uiAppKit = Target.Dependency.product(name: "OneShotUIAppKit", package: "oneshot-ui-swift")
    let uiMetal = Target.Dependency.product(name: "OneShotUIMetal", package: "oneshot-ui-swift")

    products += [
        .library(name: "StingRender", targets: ["StingRender"]),
        .executable(name: "sting-json-lsp", targets: ["JSONLanguageServer"]),
        .executable(name: "zen-lsp", targets: ["ZenLanguageServer"]),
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
                .target(name: "StingProviders", condition: .when(platforms: [.macOS])),
                .product(name: "CryptoExtras", package: "swift-crypto"),
            ],
            path: "impl/swift/Sources/StingLink"
        ),
        .target(name: "CZenParser", path: "Packages/ZenSyntax",
            sources: ["C/runtime.c", "Grammar/parser.c"], publicHeadersPath: "include",
            cSettings: [.headerSearchPath("Vendor/tree-sitter/lib/include"), .headerSearchPath("Vendor/tree-sitter/lib/src")]),
        .target(name: "ZenLanguage", dependencies: ["CZenParser"], path: "impl/swift/Sources/ZenLanguage"),
        .target(name: "StingLSP", path: "impl/swift/Sources/StingLSP"),
        .executableTarget(name: "JSONLanguageServer", dependencies: ["StingLSP"],
            path: "impl/swift/Sources/JSONLanguageServer"),
        .executableTarget(name: "ZenLanguageServer", dependencies: ["ZenLanguage", "StingLSP"],
            path: "impl/swift/Sources/ZenLanguageServer"),
        .target(
            name: "StingRender",
            dependencies: [
                "StingProtocol",
                ui,
            ],
            path: "impl/swift/Sources/StingRender"
        ),
        .target(
            name: "StingAppKit",
            dependencies: [
                "StingProtocol",
                "StingProviders",
                "StingRender",
                ui,
                uiAppKit,
                uiMetal,
            ],
            path: "impl/swift/Sources/StingAppKit"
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
                ui,
                uiAppKit,
                uiMetal,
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
                "StingLSP",
                "ZenLanguage",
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

    // Catalog fixtures inspect SDK internals. Keep them in the test bundle
    // unless an explicit preview build needs the interactive or CPU host.
    let support = "OneShotUICatalogSupport"
    let supportPath = "impl/swift/Examples/" + support
    let supportDependencies: [Target.Dependency] = ["StingRender", "StingProtocol", ui]
    if Context.environment["STING_CATALOG"] == "1" {
        products += [
            .executable(name: "OneShotUICatalog", targets: ["OneShotUICatalog"]),
            .executable(name: "OneShotUICatalogHeadless", targets: ["OneShotUICatalogHeadless"]),
        ]
        targets += [
            .target(name: support, dependencies: supportDependencies, path: supportPath),
            .executableTarget(
                name: "OneShotUICatalog",
                dependencies: [
                    "StingAppKit",
                    "StingRender",
                    "StingProtocol",
                    "OneShotUICatalogSupport",
                    ui,
                    uiAppKit,
                    uiMetal,
                ],
                path: "impl/swift/Examples/OneShotUICatalog"
            ),
            .executableTarget(
                name: "OneShotUICatalogHeadless",
                dependencies: [
                    "StingRender",
                    "StingProtocol",
                    "OneShotUICatalogSupport",
                    ui,
                    uiMetal,
                ],
                path: "impl/swift/Examples/OneShotUICatalogHeadless"
            ),
        ]
    } else {
        targets.append(.testTarget(name: support, dependencies: supportDependencies, path: supportPath))
    }
#endif

// MARK: - Package

let package = Package(
    name: "Sting",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    dependencies: packageDependencies,
    targets: targets
)
