// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PandaMacOSControl",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SMCReader", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "PandaFanControl", dependencies: ["SMCReader"], path: "Sources/App")
    ]
)
