// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ASLCode",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "aslcode", targets: ["aslcode"]),
        .library(name: "ASLCodeCore", targets: ["ASLCodeCore"]),
    ],
    targets: [
        // Everything that decides: transcript, session state machine, Sign-Speak
        // adapter, wire protocol. No camera, windows or clock.
        .target(name: "ASLCodeCore"),
        // One binary, two roles: the command Claude Code runs, and (inside
        // ASL Code.app) the camera window.
        .executableTarget(
            name: "aslcode",
            dependencies: ["ASLCodeCore"]
        ),
        .testTarget(
            name: "ASLCodeCoreTests",
            dependencies: ["ASLCodeCore"],
            exclude: ["Fixtures"]
        ),
    ]
)
