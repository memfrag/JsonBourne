// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "JSONBourne",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0")
    ],
    targets: [
        .executableTarget(
            name: "JSONBourne",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: "Sources/JSONBourne"
        )
    ]
)
