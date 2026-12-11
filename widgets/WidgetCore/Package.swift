// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "WidgetCore",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(name: "WidgetCore", targets: ["WidgetCore"]),
        .library(name: "SlimeWidgetExtension", targets: ["SlimeWidgetExtension"]),
    ],
    targets: [
        .target(
            name: "WidgetCore",
            path: "Sources/WidgetCore"
        ),
        .target(
            name: "SlimeWidgetExtension",
            dependencies: ["WidgetCore"],
            path: "Sources/SlimeWidgetExtension"
        ),
        .testTarget(
            name: "WidgetCoreTests",
            dependencies: ["WidgetCore", "SlimeWidgetExtension"],
            path: "Tests/WidgetCoreTests"
        ),
    ]
)
