// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "MeetingMinutesAutomation",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MeetingMinutesIPC", targets: ["MeetingMinutesIPC"]),
        .executable(name: "meeting-minutes", targets: ["MeetingMinutesCLI"]),
        .executable(name: "meeting-minutes-gui", targets: ["MeetingMinutesGUI"])
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            path: "Sources/CSQLite"
        ),
        .target(name: "MeetingMinutesIPC"),
        .executableTarget(
            name: "MeetingMinutesCLI",
            dependencies: ["CSQLite", "MeetingMinutesIPC"],
            resources: [
                .copy("Resources/meeting-minutes-prompt.ko.txt"),
                .copy("Resources/privacy-policy.ko.txt")
            ]
        ),
        .executableTarget(
            name: "MeetingMinutesGUI",
            dependencies: ["MeetingMinutesIPC"]
        ),
        .testTarget(
            name: "MeetingMinutesCLITests",
            dependencies: [
                "MeetingMinutesCLI",
                "MeetingMinutesGUI",
                "MeetingMinutesIPC",
                "CSQLite"
            ]
        )
    ]
)
