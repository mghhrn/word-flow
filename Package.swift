// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WordFlow",
    platforms: [.macOS(.v26)],
    targets: [
        // The TinyASR C API. scripts/build-engine.sh produces the static library.
        .target(
            name: "CTinyASR",
            linkerSettings: [.unsafeFlags(["-Lvendor/tinyasr/target/release"]), .linkedLibrary("tinyasr")]
        ),
        .systemLibrary(name: "CZlib"),
        .target(
            name: "WordFlowCore",
            dependencies: ["CTinyASR", "CZlib"],
            resources: [.copy("Languages/catalogue.json")]
        ),
        .executableTarget(name: "WordFlow", dependencies: ["WordFlowCore"]),
        // Developer tool: records test clips and measures the engine. Never part of the app.
        .executableTarget(name: "wordflow-dev", dependencies: ["WordFlowCore"]),
        .testTarget(name: "WordFlowCoreTests", dependencies: ["WordFlowCore"]),
    ]
)
