// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import PackageDescription

let package = Package(
    name: "Pointsman",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Pointsman", targets: ["Pointsman"]),
    ],
    targets: [
        // Pure logic – no UI, tested.
        .target(name: "PointsmanCore"),
        .executableTarget(
            name: "Pointsman",
            dependencies: ["PointsmanCore"],
            // Localizable.strings files are copied into the .app by scripts/build-app.sh
            exclude: ["Resources"]
        ),
        .testTarget(name: "PointsmanCoreTests", dependencies: ["PointsmanCore"]),
    ]
)
