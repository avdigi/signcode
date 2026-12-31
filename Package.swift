// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SignCode",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "signcode", targets: ["signcode"]),
        .library(name: "SignCodeCore", targets: ["SignCodeCore"]),
    ],
    targets: [
        // Everything that decides: transcript, session state machine, Sign-Speak
        // adapter, wire protocol. No camera, windows or clock.
        .target(name: "SignCodeCore"),
        // One binary, two roles: the command Claude Code runs, and (inside
        // SignCode.app) the camera window.
        .executableTarget(
            name: "signcode",
            dependencies: ["SignCodeCore"]
        ),
        .testTarget(
            name: "SignCodeCoreTests",
            dependencies: ["SignCodeCore"],
            exclude: ["Fixtures"]
        ),
    ]
)
