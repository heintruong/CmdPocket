// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CmdPocket",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CmdPocket", targets: ["CmdPocket"]),
        .executable(name: "CmdPocketHelper", targets: ["CmdPocketHelper"]),
    ],
    targets: [
        .target(name: "CmdPocketKit"),
        .executableTarget(name: "CmdPocket", dependencies: ["CmdPocketKit"]),
        .executableTarget(name: "CmdPocketHelper", dependencies: ["CmdPocketKit"]),
        .testTarget(name: "CmdPocketKitTests", dependencies: ["CmdPocketKit"]),
    ]
)
