// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VaultKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "VaultKit", targets: ["VaultKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.9.0"),
    ],
    targets: [
        .target(
            name: "VaultKit",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")]
        ),
        .testTarget(
            name: "VaultKitTests",
            dependencies: ["VaultKit"]
        ),
    ]
)
