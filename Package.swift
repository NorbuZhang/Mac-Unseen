// swift-tools-version: 6.2
// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import PackageDescription

let package = Package(
    name: "MacUnseen",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "MacUnseen", targets: ["MacUnseen"]),
        .executable(name: "fanctld", targets: ["FanService"])
    ],
    targets: [
        .target(name: "SystemMonitorBridge", publicHeadersPath: "include",
                linkerSettings: [.linkedLibrary("IOReport"), .linkedFramework("IOKit")]),
        .target(name: "AccordionDSP", publicHeadersPath: "include"),
        .target(name: "FanServiceProtocol"),
        .executableTarget(
            name: "FanService",
            dependencies: ["FanServiceProtocol"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .target(
            name: "TrackpadBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("dl")
            ]
        ),
        .executableTarget(
            name: "MacUnseen",
            dependencies: ["TrackpadBridge", "AccordionDSP", "SystemMonitorBridge", "FanServiceProtocol"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("IOKit"),
                .linkedFramework("Metal")
            ]
        ),
        .testTarget(
            name: "FanServiceTests",
            dependencies: ["FanService", "FanServiceProtocol"]
        ),
        .testTarget(
            name: "MacUnseenTests",
            dependencies: ["MacUnseen", "AccordionDSP", "SystemMonitorBridge", "FanServiceProtocol"]
        )
    ]
)
