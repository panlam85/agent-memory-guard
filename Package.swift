// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AgentMemoryGuard",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(
            name: "AgentMemoryGuard",
            targets: ["AgentMemoryGuard"]
        ),
    ],
    targets: [
        .executableTarget(
            name: "AgentMemoryGuard"
        ),
        .testTarget(
            name: "AgentMemoryGuardTests",
            dependencies: ["AgentMemoryGuard"]
        ),
    ]
)
