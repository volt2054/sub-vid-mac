// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SubVidMac",
    platforms: [
        .macOS(.v26)
    ],
    targets: [
        .target(
            name: "SubVidCore",
            path: "Sources/SubVidCore"
        ),
        .target(
            name: "SubVidEngine",
            dependencies: ["SubVidCore"],
            path: "Sources/SubVidEngine"
        ),
        .testTarget(
            name: "SubVidCoreTests",
            dependencies: ["SubVidCore", "SubVidEngine"],
            path: "Tests/SubVidCoreTests"
        ),
    ]
)
