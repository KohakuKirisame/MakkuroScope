// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

let package = Package(
    name: "MakkuroScope",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MakkuroScope", targets: ["MakkuroScope"]),
        .executable(name: "makkuro", targets: ["ScopeCLI"]),
    ],
    targets: [
        .target(name: "ScopeCore"),
        .executableTarget(name: "MakkuroScope", dependencies: ["ScopeCore"]),
        .executableTarget(name: "ScopeCLI", dependencies: ["ScopeCore"]),
        .testTarget(name: "ScopeCoreTests", dependencies: ["ScopeCore"]),
    ]
)
