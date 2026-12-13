// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacPerf",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacPerf", targets: ["MacPerf"])
    ],
    targets: [
        .executableTarget(
            name: "MacPerf",
            path: "Sources/MacPerf",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("IOKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Network")
            ]
        )
    ]
)
