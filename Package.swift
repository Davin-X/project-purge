// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ProjectPurge",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ProjectPurgeCore", targets: ["ProjectPurgeCore"]),
        .executable(name: "project-purge", targets: ["project-purge"]),
        .executable(name: "ProjectPurgeApp", targets: ["ProjectPurgeApp"]),
    ],
    targets: [
        .target(name: "ProjectPurgeCore"),
        .executableTarget(name: "project-purge", dependencies: ["ProjectPurgeCore"]),
        .executableTarget(name: "ProjectPurgeApp", dependencies: ["ProjectPurgeCore"]),
        .testTarget(name: "ProjectPurgeCoreTests", dependencies: ["ProjectPurgeCore"]),
        .testTarget(name: "ProjectPurgeAppTests", dependencies: ["ProjectPurgeApp", "ProjectPurgeCore"]),
    ]
)
