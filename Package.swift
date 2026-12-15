// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AKP03Dock",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "AKP03DockApp", targets: ["App"]),
        .executable(name: "akp03-cli", targets: ["CLI"]),
    ],
    targets: [
        // HID communication layer
        .target(
            name: "HID",
            path: "Sources/HID",
            exclude: ["AGENTS.md"],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        // Core engine (actions, profiles, status, rendering)
        .target(
            name: "Core",
            dependencies: ["HID"],
            path: "Sources/Core",
            exclude: ["AGENTS.md"]
        ),
        // SwiftUI Menu Bar Application & Configurator
        .executableTarget(
            name: "App",
            dependencies: ["HID", "Core"],
            path: "Sources/App",
            exclude: ["AGENTS.md"]
        ),
        // CLI PoC for testing
        .executableTarget(
            name: "CLI",
            dependencies: ["HID", "Core"],
            path: "Sources/CLI",
            exclude: ["AGENTS.md"]
        ),
        // Tests
        .testTarget(
            name: "AKP03DockTests",
            dependencies: ["HID", "Core"],
            path: "Tests"
        ),
    ]
)
