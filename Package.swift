// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TailDroid",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TailDroidCore",
            targets: ["TailDroidCore"]
        ),
        .executable(
            name: "TailDroidApp",
            targets: ["TailDroidApp"]
        ),
        .executable(
            name: "TailDroidAgent",
            targets: ["TailDroidAgent"]
        )
    ],
    targets: [
        .target(
            name: "TailDroidCore"
        ),
        .executableTarget(
            name: "TailDroidApp",
            dependencies: ["TailDroidCore"]
        ),
        .executableTarget(
            name: "TailDroidAgent",
            dependencies: ["TailDroidCore"]
        ),
        .testTarget(
            name: "TailDroidCoreTests",
            dependencies: ["TailDroidCore"]
        )
    ]
)
