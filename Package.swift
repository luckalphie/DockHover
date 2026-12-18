// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DockHover",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "DockHover", targets: ["DockHover"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6")],
    targets: [
        .executableTarget(
            name: "DockHover",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            resources: [.copy("Resources/en.json"), .copy("Resources/zh-CN.json")]
        ),
        .testTarget(name: "DockHoverTests", dependencies: ["DockHover"])
    ],
    swiftLanguageModes: [.v5]
)
