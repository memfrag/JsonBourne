// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "JSONBourne",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "JSONBourne", path: "Sources/JSONBourne")
    ]
)
