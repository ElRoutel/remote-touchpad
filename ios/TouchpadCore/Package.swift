// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TouchpadCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "TouchpadCore", targets: ["TouchpadCore"]),
    ],
    targets: [
        .target(name: "TouchpadCore"),
        .testTarget(name: "TouchpadCoreTests", dependencies: ["TouchpadCore"]),
    ]
)
