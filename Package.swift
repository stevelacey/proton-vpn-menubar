// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ProtonVPNMenuBar",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/getsentry/sentry-cocoa", .upToNextMajor(from: "9.38.0")),
    ],
    targets: [
        .executableTarget(name: "ProtonVPNMenuBar", dependencies: [.product(name: "Sentry", package: "sentry-cocoa")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ProtonVPNMenuBarTests", dependencies: ["ProtonVPNMenuBar"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
