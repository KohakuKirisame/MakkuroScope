// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

let features: [Target.Dependency] = ["Susuwatari", "Calcifer", "Dango", "GriefSeed", "Homura", "Sibyl", "Rebellion", "Hikaridama"]
let package = Package(
    name: "MakkuroScope",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MakkuroScope", targets: ["MakkuroScope"]),
        .executable(name: "makkuro", targets: ["ScopeCLI"]),
    ],
    targets: [
        .target(name: "Kotodama", exclude: ["Pets"], resources: [.process("Resources")],
                plugins: [.plugin(name: "KotodamaAtlasPlugin")]),
        .executableTarget(name: "KotodamaAtlasTool", path: "scripts/KotodamaAtlasTool"),
        .plugin(name: "KotodamaAtlasPlugin", capability: .buildTool(), dependencies: ["KotodamaAtlasTool"]),
        .target(name: "Susuwatari"),
        .target(name: "Calcifer", dependencies: ["Susuwatari"]),
        .target(name: "Dango", dependencies: ["Susuwatari"]),
        .target(name: "GriefSeed", dependencies: ["ScopeCore", "Susuwatari", "Calcifer", "Dango"]),
        .target(name: "Homura", dependencies: ["GriefSeed", "Susuwatari", "ScopeCore", "Calcifer", "Dango"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "ScopeCore", dependencies: ["Susuwatari", "Calcifer", "Dango"]),
        .target(name: "Sibyl", dependencies: ["ScopeCore", "Susuwatari", "Calcifer", "Dango"]),
        .target(name: "Rebellion", dependencies: ["Sibyl", "ScopeCore"]),
        .target(name: "Hikaridama", dependencies: ["ScopeCore", "Susuwatari", "Calcifer", "Dango", "Homura", "GriefSeed", "Sibyl"]),
        .executableTarget(name: "MakkuroScope", dependencies: features + ["ScopeCore", "Kotodama"]),
        .executableTarget(name: "ScopeCLI", dependencies: features + ["ScopeCore", "Kotodama"]),
        .testTarget(name: "ScopeCoreTests", dependencies: features + ["ScopeCore", "Kotodama"]),
    ]
)
