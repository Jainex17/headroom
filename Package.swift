// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v15)],
    targets: [
        // Always running, so it is Objective-C and loads neither Swift nor SwiftUI.
        .executableTarget(
            name: "Headroom", cSettings: [.unsafeFlags(["-fobjc-arc", "-Os"])],
            linkerSettings: [.linkedFramework("AppKit")]),
        // Runs only while the panel is in use.
        .executableTarget(name: "HeadroomPanel", dependencies: ["HeadroomCore"]),
        .target(name: "HeadroomCore", dependencies: ["CDiskWalk"]),
        .target(name: "CDiskWalk", linkerSettings: [.linkedFramework("CoreServices")]),
        .testTarget(name: "HeadroomCoreTests", dependencies: ["HeadroomCore"]),
    ]
)
