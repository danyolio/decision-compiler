// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DecisionCompiler",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "DecisionCompiler",
            targets: ["DecisionCompiler"]
        )
    ],
    targets: [
        .executableTarget(
            name: "DecisionCompiler",
            exclude: ["Config.swift.example"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "DecisionCompilerTests",
            dependencies: ["DecisionCompiler"]
        )
    ]
)
