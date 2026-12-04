// swift-tools-version:5.9
import PackageDescription

// Standalone experimental package. NOT referenced from Chubi's main Package.swift.
let package = Package(
    name: "Grunt",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "0.13.1"),
    ],
    targets: [
        .executableTarget(
            name: "Grunt",
            dependencies: [.product(name: "WhisperKit", package: "argmax-oss-swift")]
        ),
    ]
)
