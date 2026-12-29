// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SincrolockeNucleo",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "SincrolockeNucleo", targets: ["SincrolockeNucleo"]),
    ],
    targets: [
        .target(
            name: "SincrolockeNucleo",
            linkerSettings: [.linkedLibrary("z")]
        ),
        .testTarget(
            name: "SincrolockeNucleoTests",
            dependencies: ["SincrolockeNucleo"]
        ),
    ]
)
