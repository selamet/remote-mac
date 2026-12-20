import CoreGraphics
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

/// Stands in for the person at the Mac: the answer arrives whenever the test gives it.
final class Decision: @unchecked Sendable {
    private let lock = NSLock(); private var value: Bool?
    func give(_ answer: Bool) { lock.lock(); value = answer; lock.unlock() }
    func wait() async -> Bool {
        while true {
            lock.lock(); let v = value; lock.unlock()
            if let v { return v }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

@Suite struct ApprovalTests {
    @Test func aTrustedDeviceIsWelcomedWithoutAsking() async {
        let device = DeviceKey()
        let h = SessionHarness(device: device, trusted: [device.publicKey], answer: { false })
        #expect(await h.handshake())
        #expect(h.authenticated.isSet)
        #expect(h.received() == [.welcome])
        #expect(h.asked.all.isEmpty)
        await h.session.connectionClosed()
    }

    @Test func anUnknownDeviceWaitsAndIsLetInOnceApproved() async {
        let decision = Decision()
        let h = SessionHarness(trusted: [], answer: { await decision.wait() })
        await h.handshake(name: "Selamet'in iPhone'u")
        #expect(h.received() == [.approvalPending])
        #expect(!h.authenticated.isSet)
        #expect(await eventually { h.asked.all.count == 1 })
        #expect(h.asked.all[0].0 == DeviceInfo(publicKey: h.device.publicKey, name: "Selamet'in iPhone'u"))
        #expect(h.asked.all[0].1 == h.keys.approvalCode(devicePublicKey: h.device.publicKey))
        // Nothing works while waiting.
        await h.send(.configure(width: 640, height: 360, fps: 60))
        #expect(h.source.starts.isEmpty)
        decision.give(true)
        #expect(await eventually { h.authenticated.isSet })
        #expect(h.received() == [.welcome])
        await h.send(.configure(width: 640, height: 360, fps: 60))
        #expect(h.source.starts.count == 1)
        await h.session.connectionClosed()
    }

    @Test func aRefusedDeviceIsToldSoAndNeverGetsIn() async {
        let h = SessionHarness(trusted: [], answer: { false })
        await h.handshake()
        #expect(await eventually { h.ended.isSet })
        #expect(h.received() == [.approvalPending, .bye(.denied)])
        #expect(!h.authenticated.isSet); #expect(h.channel.closed)
    }

    @Test func anUnansweredRequestExpires() async {
        let decision = Decision()
        let h = SessionHarness(trusted: [], answer: { await decision.wait() }, approvalTimeout: .milliseconds(150))
        await h.handshake()
        #expect(await eventually { h.ended.isSet })
        #expect(h.received() == [.approvalPending, .bye(.approvalExpired)])
        // A late yes changes nothing.
        decision.give(true)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!h.authenticated.isSet)
    }

    @Test func aDeviceThatGivesUpWhileWaitingEndsTheRequest() async {
        let decision = Decision()
        let h = SessionHarness(trusted: [], answer: { await decision.wait() })
        await h.handshake()
        await h.send(.bye(.userQuit))
        #expect(h.ended.isSet)
        decision.give(true)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!h.authenticated.isSet)
    }

    @Test func aCopiedPublicKeyWithoutItsPrivateKeyIsRejected() async {
        // The impostor knows the shared key and a trusted device's public key, but cannot sign.
        let h = SessionHarness(trusted: nil)
        await h.handshake(signWith: DeviceKey())
        #expect(h.received() == [.bye(.authFailed)])
        #expect(!h.authenticated.isSet); #expect(h.channel.closed)
    }

    @Test func aClientThatSkipsIdentifyingItselfGetsNowhere() async {
        let h = SessionHarness(trusted: nil)
        await h.handshake(identify: false)
        await h.send(.configure(width: 640, height: 360, fps: 60))
        #expect(h.received() == [.bye(.protocolError)])
        #expect(h.source.starts.isEmpty); #expect(!h.authenticated.isSet)
    }

    @Test func anApprovedDeviceIsRememberedByTheServer() async throws {
        let shared = SharedKey.generate()
        let store = TrustedDeviceStore(url: nil)
        let server = HostServer(shared: shared, controlPort: 47930, mediaPort: 47931, frameSource: { FakeFrameSource() },
                                inputSink: RecordingSink(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) },
                                trusted: store)
        server.onApprovalRequest = { [weak server] request in server?.answer(request.id, allow: true) }
        try server.start(); defer { server.stop() }
        let device = DeviceKey()

        let first = TestPeer(port: 47930)
        guard var (_, opener) = await first.handshake(shared: shared, device: device) else { Issue.record("handshake"); return }
        var messages: [ControlMessage] = []
        for _ in 0..<2 { if let p = await first.next() { messages.append(try ControlMessage(decoding: try opener.open(p))) } }
        #expect(messages == [.approvalPending, .welcome])
        #expect(store.contains(device.publicKey))
        first.cancel()
        #expect(await eventually { first.closed })
        try? await Task.sleep(for: .milliseconds(200))

        // The second time nobody is asked.
        server.onApprovalRequest = { _ in Issue.record("asked again") }
        let second = TestPeer(port: 47930)
        guard var (_, opener2) = await second.handshake(shared: shared, device: device) else { Issue.record("handshake"); return }
        let reply = await second.next()
        #expect(try reply.map { try ControlMessage(decoding: try opener2.open($0)) } == .welcome)
        second.cancel()
    }

    @Test func aWaitingRequestIsClosedWhenTheDeviceLeaves() async throws {
        let shared = SharedKey.generate()
        let server = HostServer(shared: shared, controlPort: 47932, mediaPort: 47933, frameSource: { FakeFrameSource() },
                                inputSink: RecordingSink(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) },
                                trusted: TrustedDeviceStore(url: nil))
        let opened = Flag(), closed = Flag()
        server.onApprovalRequest = { _ in opened.set() }
        server.onApprovalClosed = { _ in closed.set() }
        try server.start(); defer { server.stop() }
        let peer = TestPeer(port: 47932)
        _ = await peer.handshake(shared: shared)
        #expect(await eventually { opened.isSet })
        peer.cancel()
        #expect(await eventually { closed.isSet })
    }
}
