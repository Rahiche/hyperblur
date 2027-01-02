// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "HyperBlurMetal",
  platforms: [.iOS(.v15), .macOS(.v12)],
  products: [
    .library(name: "HyperBlurMetal", targets: ["HyperBlurMetal"])
  ],
  targets: [
    .target(name: "HyperBlurMetal", resources: [.process("HyperBlur.metal")]),
    .testTarget(name: "HyperBlurMetalTests", dependencies: ["HyperBlurMetal"])
  ]
)
