// swift-tools-version:6.0
import PackageDescription

let package = Package(
  name: "Clipsmith",
  platforms: [.macOS(.v15)],
  targets: [
    .target(name: "ClipsmithCore"),
    .executableTarget(name: "Clipsmith", dependencies: ["ClipsmithCore"]),
    .testTarget(name: "ClipsmithCoreTests", dependencies: ["ClipsmithCore"]),
  ],
  swiftLanguageModes: [.v5]
)
