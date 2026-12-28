// swift-tools-version: 6.0
import PackageDescription

/// The windows are a tenth smaller on disk and open as fast. The scan in HeadroomCore stays built for speed.
let small: [SwiftSetting] = [.unsafeFlags(["-Osize"], .when(configuration: .release))]
/// Nothing loads these programs as a library, so they need no list of public names. The linker can then drop what is not used.
let lean: [LinkerSetting] = [.unsafeFlags(["-Xlinker", "-no_exported_symbols"], .when(configuration: .release))]

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v15)],
    targets: [
        // Always running, so it is Objective-C and loads neither Swift nor SwiftUI.
        .executableTarget(
            name: "Headroom", dependencies: ["CSchedule"], cSettings: [.unsafeFlags(["-fobjc-arc", "-Os"])],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon"), .linkedFramework("IOKit")]),
        // Runs for a moment after each copy.
        .executableTarget(name: "HeadroomClip", dependencies: ["HeadroomCore"], swiftSettings: small, linkerSettings: lean),
        // Runs only while the panel is in use.
        .executableTarget(name: "HeadroomPanel", dependencies: ["HeadroomCore"], swiftSettings: small, linkerSettings: lean),
        .target(name: "HeadroomCore", dependencies: ["CDiskWalk", "CSchedule"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "CSchedule"),
        .target(name: "CDiskWalk", linkerSettings: [.linkedFramework("CoreServices")]),
        .testTarget(name: "HeadroomCoreTests", dependencies: ["HeadroomCore"]),
    ]
)
