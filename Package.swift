// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SonyBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SonyBar", targets: ["SonyBar"])
    ],
    targets: [
        .executableTarget(
            name: "SonyBar",
            path: "Sources/SonyBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "SonyBarTests",
            dependencies: ["SonyBar"],
            path: "Tests/SonyBarTests"
        )
    ]
)
