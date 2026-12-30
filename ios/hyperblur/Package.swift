// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "hyperblur",
    platforms: [.iOS(.v13)],
    products: [.library(name: "hyperblur", targets: ["hyperblur"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [.target(
        name: "hyperblur",
        dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")],
        linkerSettings: [
            .linkedFramework("AVFoundation"), .linkedFramework("VideoToolbox"),
            .linkedFramework("Metal"), .linkedFramework("CoreVideo"), .linkedFramework("CoreMedia")
        ]
    )],
    cxxLanguageStandard: .cxx17
)
