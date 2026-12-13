// swift-tools-version:6.0
// Paquete para compilar la app con xtool (Linux/Windows/macOS sin Xcode).
// El proyecto de XcodeGen (project.yml) sigue sirviendo para compilar en una Mac.
import PackageDescription

let package = Package(
    name: "RemoteTouchpad",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "RemoteTouchpad", targets: ["RemoteTouchpad"]),
    ],
    dependencies: [
        .package(path: "TouchpadCore"),
    ],
    targets: [
        .target(
            name: "RemoteTouchpad",
            dependencies: [.product(name: "TouchpadCore", package: "TouchpadCore")],
            path: "RemoteTouchpad"
        ),
    ],
    swiftLanguageModes: [.v5]
)
