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
            path: "toView/toView/Core",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "toViewCoreTests",
            dependencies: ["toViewCore"],
            path: "Tests/toViewCoreTests"
        ),
        .target(
            name: "ChromeNativeHostCore",
            path: "toView",
            exclude: [
                "ChromeNativeHostMain",
                "toView",
                "toView Extension",
                "toView.xcodeproj"
            ],
            sources: [
                "Shared/LocalBridgeProtocol.swift",
                "ChromeNativeHost/ChromeNativeMessagingHost.swift"
            ]
        ),
        .executableTarget(
            name: "toViewChromeHost",
            dependencies: ["ChromeNativeHostCore"],
            path: "toView/ChromeNativeHostMain"
        ),
        .testTarget(
            name: "ChromeNativeHostTests",
            dependencies: ["ChromeNativeHostCore"],
            path: "Tests/ChromeNativeHostTests"
        )
    ]
)
