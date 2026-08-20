// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "toView",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "toViewCore", targets: ["toViewCore"]),
        .executable(name: "toViewChromeHost", targets: ["toViewChromeHost"])
    ],
    targets: [
        .target(
            name: "toViewCore",
            path: "Storage",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "toViewCoreTests",
            dependencies: ["toViewCore"],
            path: "Development/Tests/toViewCoreTests"
        ),
        .target(
            name: "ChromeNativeHostCore",
            path: "Backend",
            exclude: [
                "Bridge/LocalBridgeServer.swift",
                "ChromeNativeHost/Executable"
            ],
            sources: [
                "Bridge/LocalBridgeProtocol.swift",
                "ChromeNativeHost/Core/ChromeNativeMessagingHost.swift"
            ]
        ),
        .executableTarget(
            name: "toViewChromeHost",
            dependencies: ["ChromeNativeHostCore"],
            path: "Backend/ChromeNativeHost/Executable"
        ),
        .testTarget(
            name: "ChromeNativeHostTests",
            dependencies: ["ChromeNativeHostCore"],
            path: "Development/Tests/ChromeNativeHostTests"
        ),
        .target(
            name: "toViewUpdateCore",
            path: "Features/SoftwareUpdate",
            exclude: ["GitHubUpdateService.swift"]
        ),
        .testTarget(
            name: "toViewUpdateCoreTests",
            dependencies: ["toViewUpdateCore"],
            path: "Development/Tests/toViewUpdateCoreTests"
        )
    ]
)
