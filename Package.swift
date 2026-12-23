// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

let features: [Target.Dependency] = ["Susuwatari", "Calcifer", "Dango", "GriefSeed", "Homura"]
let package = Package(
    name: "MakkuroScope",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MakkuroScope", targets: ["MakkuroScope"]),
        .executable(name: "makkuro", targets: ["ScopeCLI"]),
    ],
    targets: [
        .target(name: "Susuwatari"),
        .target(name: "Calcifer", dependencies: ["Susuwatari"]),
        .target(name: "Dango", dependencies: ["Susuwatari"]),
        .target(name: "GriefSeed", dependencies: ["Calcifer"]),
        .target(name: "Homura", dependencies: ["GriefSeed", "Susuwatari"]),
        .target(name: "ScopeCore", dependencies: ["Susuwatari", "Calcifer", "Dango"]),
        .executableTarget(name: "MakkuroScope", dependencies: features + ["ScopeCore"]),
        .executableTarget(name: "ScopeCLI", dependencies: ["ScopeCore", "Susuwatari", "Dango", "Calcifer"]),
        .testTarget(name: "ScopeCoreTests", dependencies: features + ["ScopeCore"]),
    ]
)
