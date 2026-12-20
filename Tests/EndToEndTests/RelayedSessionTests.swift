import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore
@testable import RemoteHostCore

/// The real relay, started for one test on ports of its own.
final class LocalRelay {
    private let process = Process()
    let route: RelayRoute

    init?(tcpPort: UInt16, udpPort: UInt16) {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("relay/relay_server.py")
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path]
        process.environment = (ProcessInfo.processInfo.environment).merging(
            ["RELAY_TCP_PORT": String(tcpPort), "RELAY_UDP_PORT": String(udpPort)]) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        route = RelayRoute(host: "127.0.0.1", tcpPort: tcpPort, udpPort: udpPort)
        guard (try? process.run()) != nil else { return nil }
        // Give it a moment to start listening.
        Thread.sleep(forTimeInterval: 0.6)
        guard process.isRunning else { return nil }
    }

    deinit { if process.isRunning { process.terminate() } }
}

@Suite(.serialized) struct RelayedSessionTests {
    @Test func aSessionThroughTheRelayCarriesVideoAndKeys() async throws {
        let relay = try #require(LocalRelay(tcpPort: 48010, udpPort: 48011))
        let shared = SharedKey.generate(); let recorder = KeyRecorder()
        // The Mac's own ports are not used by the client at all.
        let server = makeLoopbackServer(shared, port: 48020, sink: recorder)
        try server.start(); defer { server.stop() }
        server.attachRelay(relay.route)

        let frames = Box<EncodedFrame>(), states = Box<ClientState>()
        let client = ClientTransport(host: "192.0.2.1", shared: shared, device: DeviceKey(), deviceName: "Test", relay: relay.route)
        client.onFrame = { frames.add($0) }; client.onState = { states.add($0) }
        client.configure(width: 640, height: 360, fps: 30)
        try? await Task.sleep(for: .milliseconds(400))
        client.connect()
        #expect(await eventually { frames.all.count >= 10 })
        client.send(.key(code: 12, down: true, flags: 0))
        #expect(await eventually { recorder.keys == [12] })
        client.disconnect()

        // The Mac waits at the relay again, so the next session gets through too.
        let again = Box<ClientState>()
        let second = ClientTransport(host: "192.0.2.1", shared: shared, device: DeviceKey(), deviceName: "Test", relay: relay.route)
        second.onState = { again.add($0) }
        second.configure(width: 640, height: 360, fps: 30)
        try? await Task.sleep(for: .milliseconds(600))
        second.connect()
        #expect(await eventually { again.all.contains { if case .streaming = $0 { return true } else { return false } } })
        second.disconnect()
    }

    @Test func aClientIsToldWhenTheMacIsNotAtTheRelay() async throws {
        let relay = try #require(LocalRelay(tcpPort: 48030, udpPort: 48031))
        let states = Box<ClientState>()
        let client = ClientTransport(host: "192.0.2.1", shared: SharedKey.generate(), device: DeviceKey(), deviceName: "Test", relay: relay.route)
        client.onState = { states.add($0) }
        client.connect()
        #expect(await eventually { states.all.contains(.ended(ClientTransport.offlineMessage)) })
    }
}
