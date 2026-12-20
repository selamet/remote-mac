import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore
@testable import RemoteHostCore

@Suite(.serialized) struct PresenceProbeTests {
    @Test func aMacOnTheSameNetworkIsLocal() async throws {
        let shared = SharedKey.generate()
        let server = makeLoopbackServer(shared, port: 48060)
        try server.start(); defer { server.stop() }
        let code = PairingCode(name: "127.0.0.1", address: nil, key: shared)
        #expect(await PresenceProbe.check(code, controlPort: 48060, relay: nil) == .local)
    }

    @Test func askingDoesNotDisturbASessionInProgress() async throws {
        let shared = SharedKey.generate()
        let server = makeLoopbackServer(shared, port: 48064)
        try server.start(); defer { server.stop() }
        let frames = Box<EncodedFrame>(), states = Box<ClientState>()
        let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 48064, mediaPort: 48065)
        client.onFrame = { frames.add($0) }; client.onState = { states.add($0) }
        client.configure(width: 640, height: 360, fps: 30)
        client.connect()
        #expect(await eventually { frames.all.count >= 5 })
        let code = PairingCode(name: "127.0.0.1", address: nil, key: shared)
        #expect(await PresenceProbe.check(code, controlPort: 48064, relay: nil) == .local)
        let before = frames.all.count
        #expect(await eventually { frames.all.count >= before + 10 })
        #expect(!states.all.contains { if case .ended = $0 { return true } else { return false } })
        client.disconnect()
    }

    @Test func aMacWaitingAtTheRelayIsRemoteAndStaysReachable() async throws {
        let relay = try #require(LocalRelay(tcpPort: 48050, udpPort: 48051))
        let shared = SharedKey.generate()
        let server = makeLoopbackServer(shared, port: 48062)
        try server.start(); defer { server.stop() }
        server.attachRelay(relay.route)
        try? await Task.sleep(for: .milliseconds(400))
        // Its own address is one nothing answers on, as when the phone is on another network.
        let code = PairingCode(name: "192.0.2.1", address: nil, key: shared)
        #expect(await PresenceProbe.check(code, controlPort: 48062, relay: relay.route, localTimeout: 0.5) == .remote)

        let states = Box<ClientState>()
        let client = ClientTransport(host: "192.0.2.1", shared: shared, device: DeviceKey(), deviceName: "Test", relay: relay.route)
        client.onState = { states.add($0) }
        client.configure(width: 640, height: 360, fps: 30)
        client.connect()
        #expect(await eventually { states.all.contains { if case .streaming = $0 { return true } else { return false } } })
        client.disconnect()
    }

    @Test func aMacNobodyAnswersForIsOffline() async throws {
        let relay = try #require(LocalRelay(tcpPort: 48052, udpPort: 48053))
        let code = PairingCode(name: "192.0.2.1", address: nil, key: .generate())
        #expect(await PresenceProbe.check(code, controlPort: 48066, relay: relay.route, localTimeout: 0.5) == .offline)
        #expect(await PresenceProbe.check(code, controlPort: 48066, relay: nil, localTimeout: 0.5) == .offline)
    }
}
