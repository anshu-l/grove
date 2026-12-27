// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Grove",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GroveCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "GroveUI", dependencies: ["GroveCore"]),
        .executableTarget(name: "Grove", dependencies: ["GroveUI"]),
        // XCTest is not part of Command Line Tools, so checks and captures are plain programs.
        .executableTarget(name: "GroveCheck", dependencies: ["GroveCore"]),
        .executableTarget(name: "GroveShots", dependencies: ["GroveUI"]),
    ],
    swiftLanguageModes: [.v5]
)
