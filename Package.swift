// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RemoteMac",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        // What the iPhone app (separate repository) links against.
        .library(name: "RemoteKit", targets: ["RemoteKit"]),
        .library(name: "RemoteClientCore", targets: ["RemoteClientCore"]),
        .library(name: "RemoteUI", targets: ["RemoteUI"]),
    ],
    targets: [
        .target(name: "RemoteKit"),
        .target(name: "RemoteHostCore", dependencies: ["RemoteKit"]),
        .target(name: "RemoteClientCore", dependencies: ["RemoteKit"]),
        .target(name: "RemoteUI", dependencies: ["RemoteKit"]),
        // The local control socket the app opens for the `remote-mac` command, and what the command draws.
        .target(name: "RemoteControlCore"),
        // The `remote-mac` command: shares this Mac from a terminal by talking to the running app.
        .executableTarget(name: "remote-mac", dependencies: ["RemoteControlCore"], path: "Sources/RemoteMacCLI"),
        // The one Mac app: it connects to other Macs and, when sharing is turned on, lets this one be controlled.
        .executableTarget(name: "RemoteMac", dependencies: ["RemoteKit", "RemoteHostCore", "RemoteClientCore", "RemoteUI", "RemoteControlCore"]),
        .testTarget(name: "RemoteKitTests", dependencies: ["RemoteKit"]),
        .testTarget(name: "RemoteHostCoreTests", dependencies: ["RemoteHostCore"]),
        .testTarget(name: "RemoteClientCoreTests", dependencies: ["RemoteClientCore"]),
        .testTarget(name: "RemoteUITests", dependencies: ["RemoteUI"]),
        .testTarget(name: "RemoteControlCoreTests", dependencies: ["RemoteControlCore"]),
        .testTarget(name: "EndToEndTests", dependencies: ["RemoteKit", "RemoteHostCore", "RemoteClientCore"]),
    ],
    swiftLanguageModes: [.v5]
)
