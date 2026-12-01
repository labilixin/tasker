// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Tasker",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Tasker", targets: ["TaskerApp"]),
        .executable(name: "tasker-cli", targets: ["TaskerCLI"])
    ],
    targets: [
        .target(name: "TaskerCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "TaskerApp", dependencies: ["TaskerCore"]),
        .executableTarget(name: "TaskerCLI", dependencies: ["TaskerCore"]),
        .testTarget(name: "TaskerCoreTests", dependencies: ["TaskerCore"]),
        .testTarget(name: "TaskerAppTests", dependencies: ["TaskerApp", "TaskerCore"])
    ]
)
