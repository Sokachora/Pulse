// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Pulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Pulse", targets: ["Pulse"])
    ],
    targets: [
        .target(
            name: "PulseProc",
            path: "Sources/PulseProc",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("proc")
            ]
        ),
        .executableTarget(
            name: "Pulse",
            dependencies: ["PulseProc"],
            path: "Sources/Pulse",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("SwiftUI"),
                .linkedLibrary("proc")
            ]
        ),
        .testTarget(
            name: "PulseTests",
            dependencies: ["Pulse"],
            path: "Tests/PulseTests"
        )
    ]
)
