// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DockHover",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DockHover", targets: ["DockHover"]),
        .executable(name: "DockHoverLauncher", targets: ["DockHoverLauncher"]),
    ],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6")],
    targets: [
        .target(name: "LauncherShared"),
        .executableTarget(
            name: "DockHover",
            dependencies: ["LauncherShared", .product(name: "Sparkle", package: "Sparkle")],
            resources: [.copy("Resources/en.json"), .copy("Resources/zh-CN.json")]
        ),
        .executableTarget(
            name: "DockHoverLauncher",
            dependencies: ["LauncherShared"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "DockHoverTests", dependencies: ["DockHover", "DockHoverLauncher", "LauncherShared"])
    ],
    swiftLanguageModes: [.v6]
)
