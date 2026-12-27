// swift-tools-version: 6.4

import PackageDescription

// AltoFile: coordinated, conflict-checked, never-overwriting file I/O for
// Apple platforms. Foundation only.

let swiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "AltoFile",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
    ],
    products: [
        .library(name: "AltoFile", targets: ["AltoFile"])
    ],
    dependencies: [
        // Documentation only: `swift package generate-documentation`
        // (script/docs.sh). Plugins are not linked into AltoFile's clients.
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.4.0")
    ],
    targets: [
        .target(
            name: "AltoFile",
            path: "Sources/AltoFile",
            // `stat`, `lstat` and `fstat` are required-reason APIs: apps that
            // link AltoFile inherit this declaration in their privacy report
            resources: [.copy("PrivacyInfo.xcprivacy")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "AltoFileTests",
            dependencies: ["AltoFile"],
            path: "Tests/AltoFileTests",
            swiftSettings: swiftSettings
        ),
    ]
)
