// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MicGate",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MicGateCore", targets: ["MicGateCore"]),
        .executable(name: "MicGate", targets: ["MicGate"])
    ],
    targets: [
        .target(name: "MicGateCore"),
        .executableTarget(name: "MicGate", dependencies: ["MicGateCore"]),
        .testTarget(name: "MicGateCoreTests", dependencies: ["MicGateCore"])
    ]
)
