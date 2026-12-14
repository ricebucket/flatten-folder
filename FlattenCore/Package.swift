// swift-tools-version: 6.0
import PackageDescription

// The flattening engine, shared by the app and the Finder extension and tested on its own:
//   swift test --package-path FlattenCore
let package = Package(
    name: "FlattenCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FlattenCore", targets: ["FlattenCore"]),
    ],
    targets: [
        // Messages and report text, in English and Simplified Chinese.
        .target(name: "FlattenCore", resources: [.process("Localizable.xcstrings")]),
        .testTarget(name: "FlattenCoreTests", dependencies: ["FlattenCore"]),
    ]
)
