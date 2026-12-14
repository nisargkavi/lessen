// swift-tools-version: 6.2
import PackageDescription

// Allows the same encoder tests to run without opening the Xcode project.
let package = Package(
    name: "VideoOptimizerCore",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "VideoOptimizerCore",
            path: "VideoOptimizer",
            exclude: ["Application.swift", "ComparisonView.swift", "Bubble.swift", "Bubble.icns", "ContentView.swift",
                      "FilmRenderer.swift", "Info.plist", "Shaders"],
            sources: ["Optimizer.swift", "Session.swift"],
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        .testTarget(name: "OptimizerTests", dependencies: ["VideoOptimizerCore"], path: "Tests"),
    ]
)
