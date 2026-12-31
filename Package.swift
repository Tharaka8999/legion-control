// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LegionControl",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CDDC", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .executableTarget(name: "LegionControl", dependencies: ["CDDC"]),
    ],
    swiftLanguageModes: [.v5]
)
