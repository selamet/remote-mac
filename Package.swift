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
        // The one Mac app: it connects to other Macs and, when sharing is turned on, lets this one be controlled.
        .executableTarget(name: "RemoteMac", dependencies: ["RemoteKit", "RemoteHostCore", "RemoteClientCore", "RemoteUI"]),
        .testTarget(name: "RemoteKitTests", dependencies: ["RemoteKit"]),
        .testTarget(name: "RemoteHostCoreTests", dependencies: ["RemoteHostCore"]),
        .testTarget(name: "RemoteClientCoreTests", dependencies: ["RemoteClientCore"]),
        .testTarget(name: "RemoteUITests", dependencies: ["RemoteUI"]),
        .testTarget(name: "EndToEndTests", dependencies: ["RemoteKit", "RemoteHostCore", "RemoteClientCore"]),
    ],
    swiftLanguageModes: [.v5]
)
