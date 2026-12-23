// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "HeadroomCore", dependencies: ["CDiskWalk"]),
        .target(name: "CDiskWalk", linkerSettings: [.linkedFramework("CoreServices")]),
        .testTarget(name: "HeadroomCoreTests", dependencies: ["HeadroomCore"]),
    ]
)
