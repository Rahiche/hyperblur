// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "hyperblur_metal",
  platforms: [.iOS(.v15), .macOS(.v12)],
  products: [.library(name: "hyperblur-metal", targets: ["hyperblur_metal"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [.target(name: "hyperblur_metal", dependencies: [
    .product(name: "FlutterFramework", package: "FlutterFramework")
  ])]
)
