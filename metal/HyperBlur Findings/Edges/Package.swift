// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "EdgeCheck", platforms: [.macOS(.v12)],
  targets: [
    .target(name: "HyperBlurMetal", resources: [.process("HyperBlur.metal")]),
    .executableTarget(name: "EdgeCheck", dependencies: ["HyperBlurMetal"])
  ])
