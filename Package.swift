// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Pomodoro",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "Pomodoro", targets: ["Pomodoro"])
    ],
    targets: [
        .executableTarget(
            name: "Pomodoro",
            path: "Pomodoro",
            exclude: [
                "Resources/Info.plist"
            ]
        ),
        .testTarget(
            name: "PomodoroTests",
            dependencies: ["Pomodoro"],
            path: "Tests/PomodoroTests"
        )
    ]
)
