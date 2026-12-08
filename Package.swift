// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChromecastRemote",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ChromecastRemote",
            path: "Sources",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
