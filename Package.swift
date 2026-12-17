// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NetPlugin",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NetPlugin", targets: ["NetPlugin"]),
        .library(name: "NetPluginCore", targets: ["NetPluginCore"])
    ],
    targets: [
        .target(
            name: "NetPluginCore",
            path: "Sources/NetPluginCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreWLAN")
            ]
        ),
        .executableTarget(
            name: "NetPlugin",
            dependencies: ["NetPluginCore"],
            path: "Sources/NetPlugin"
        ),
        .testTarget(
            name: "NetPluginCoreTests",
            dependencies: ["NetPluginCore"],
            path: "Tests/NetPluginCoreTests"
        )
    ]
)
