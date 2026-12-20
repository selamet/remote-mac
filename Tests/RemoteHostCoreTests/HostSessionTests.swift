import CoreGraphics
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Test func handshakeThenConfigureStartsStreamAndSendsStreamInfo() async throws {
    let h = SessionHarness()
    #expect(await h.handshake())
    #expect(h.authenticated.isSet)
    await h.send(.configure(width: 640, height: 360, fps: 60))
    #expect(h.source.starts.map(\.0) == [PixelSize(width: 640, height: 360)])
    #expect(h.received() == [.streamInfo(width: 640, height: 360, displayWidth: 1280, displayHeight: 720)])
    for i in 1...3 { h.source.emit(.frame(syntheticBuffer(width: 640, height: 360, seed: i), captureTime: UInt64(i))) }
    #expect(await eventually { !h.channel.medias.isEmpty })
    let (kind, body) = try MediaPacket.unwrap(try h.mediaOpener.open(h.channel.medias[0]))
    let packet = try VideoPacket(decoding: body)
    #expect(kind == .video); #expect(packet.frame == 1); #expect(packet.isKeyframe)
    #expect(h.channel.medias.allSatisfy { $0.count <= 1200 })
    await h.session.connectionClosed()
}

@Test func wrongProofEndsSessionWithAuthFailedAndNeverStartsCapture() async throws {
    let h = SessionHarness()
    await h.handshake(clientKey: try SharedKey(raw: Data(repeating: 9, count: 32)))
    #expect(h.plaintext().last == .bye(.authFailed))
    #expect(h.channel.closed); #expect(h.ended.isSet); #expect(!h.authenticated.isSet)
    await h.send(.configure(width: 640, height: 360, fps: 60))
    #expect(h.source.starts.isEmpty)
}

@Test func messageBeforeHandshakeIsProtocolError() async {
    let h = SessionHarness()
    await h.session.receiveControl(ControlMessage.configure(width: 640, height: 360, fps: 60).encoded())
    #expect(h.plaintext() == [.bye(.protocolError)])
    #expect(h.channel.closed); #expect(h.source.starts.isEmpty)
}

@Test func versionMismatchIsProtocolError() async {
    let h = SessionHarness()
    #expect(!(await h.handshake(version: 99)))
    #expect(h.plaintext() == [.bye(.protocolError)]); #expect(h.channel.closed)
}

@Test func burstOfConfiguresReconfiguresOnce() async {
    let h = SessionHarness(debounce: .milliseconds(100))
    await h.handshake()
    await h.send(.configure(width: 640, height: 360, fps: 60))
    for w in [700, 760, 820, 900, 1000] as [UInt16] { await h.send(.configure(width: w, height: 600, fps: 60)) }
    #expect(h.source.reconfigures.isEmpty)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(h.source.reconfigures.map(\.0) == [PixelSize(width: 1000, height: 562)])
    #expect(h.source.starts.count == 1)
    #expect(h.received().last == .streamInfo(width: 1000, height: 562, displayWidth: 1280, displayHeight: 720))
    await h.session.connectionClosed()
}

@Test func captureStoppedSendsByeAndEnds() async {
    let h = SessionHarness()
    await h.handshake()
    await h.send(.configure(width: 640, height: 360, fps: 60))
    _ = h.received()
    h.source.emit(.stopped("display asleep"))
    #expect(await eventually { h.ended.isSet })
    #expect(h.received() == [.bye(.captureStopped)]); #expect(h.channel.closed)
}

@Test func connectionClosedReleasesHeldKeysAndStopsSource() async {
    let h = SessionHarness()
    await h.handshake()
    await h.send(.configure(width: 640, height: 360, fps: 60))
    await h.send(.key(code: 55, down: true, flags: 0x10_0000))
    await h.send(.button(index: 0, down: true, x: 0, y: 0, clicks: 1))
    await h.session.connectionClosed()
    #expect(h.sink.calls.suffix(2) == [.key(55, false, 0), .button(0, false, CGPoint(x: 0, y: 0), 1)])
    #expect(h.source.stops == 1); #expect(h.ended.isSet)
    await h.session.connectionClosed()
    #expect(h.source.stops == 1)
}

@Test func keyAndButtonMessagesReachTheSink() async {
    let h = SessionHarness()
    await h.handshake()
    await h.send(.key(code: 8, down: true, flags: 0x10_0000))
    await h.send(.button(index: 1, down: true, x: 65535, y: 65535, clicks: 2))
    #expect(h.sink.calls == [.key(8, true, 0x10_0000), .button(1, true, CGPoint(x: 1279, y: 719), 2)])
    await h.session.connectionClosed()
}

@Test func pointerDatagramReachesTheSinkMappedToDisplay() async {
    let h = SessionHarness()
    await h.handshake()
    await h.sendInput(.pointer(x: 65535, y: 0))
    await h.sendInput(.scroll(dx: 2, dy: -3, phase: 4, momentum: 0))
    #expect(h.sink.calls == [.pointer(CGPoint(x: 1279, y: 0)), .scroll(2, -3, 4, 0)])
}

@Test func replayedInputDatagramIsIgnored() async {
    let h = SessionHarness()
    await h.handshake()
    let datagram = await h.sendInput(.pointer(x: 0, y: 0))
    #expect(!(await h.session.receiveMedia(datagram)))
    #expect(!(await h.session.receiveMedia(Data(repeating: 1, count: 40))))
    #expect(h.sink.calls.count == 1)
}

@Test func pingIsAnsweredWithHostClock() async {
    let h = SessionHarness()
    await h.handshake()
    await h.send(.ping(clientTime: 42))
    #expect(h.received() == [.pong(clientTime: 42, hostTime: 777)])
}

@Test func hostDisconnectSendsUserQuitByeAndEnds() async {
    let h = SessionHarness()
    await h.handshake()
    await h.session.disconnect()
    #expect(h.received() == [.bye(.userQuit)])
    #expect(h.channel.closed); #expect(h.ended.isSet)
}

@Test func mediaBeforeHandshakeIsIgnored() async {
    let h = SessionHarness()
    #expect(!(await h.session.receiveMedia(Data(repeating: 0, count: 64))))
    #expect(h.sink.calls.isEmpty)
}

private func makeServer(_ shared: SharedKey, port: UInt16, timeout: Duration = .seconds(5)) -> HostServer {
    HostServer(shared: shared, controlPort: port, mediaPort: port + 1, frameSource: { FakeFrameSource() }, inputSink: RecordingSink(),
               displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) }, handshakeTimeout: timeout)
}

@Test func secondClientIsRejectedWithBusy() async throws {
    let shared = SharedKey.generate()
    let server = makeServer(shared, port: 47910)
    try server.start(); defer { server.stop() }
    let first = TestPeer(port: 47910)
    var crypto = try #require(await first.handshake(shared: shared, welcomed: true))
    first.send(crypto.0.seal(ControlMessage.ping(clientTime: 1).encoded()))
    let pong = try #require(await first.next())
    guard case .pong(clientTime: 1, hostTime: _) = try ControlMessage(decoding: crypto.1.open(pong)) else {
        Issue.record("first session did not answer its ping"); return
    }

    // The newcomer learns the Mac is busy only after proving it knows the key.
    let second = TestPeer(port: 47910)
    var secondCrypto = try #require(await second.handshake(shared: shared))
    let reply = try #require(await second.next())
    #expect(try ControlMessage(decoding: secondCrypto.1.open(reply)) == .bye(.busy))
    #expect(await eventually { second.closed })

    first.send(crypto.0.seal(ControlMessage.ping(clientTime: 2).encoded()))
    let again = try #require(await first.next())
    guard case .pong(clientTime: 2, hostTime: _) = try ControlMessage(decoding: crypto.1.open(again)) else {
        Issue.record("first session stopped answering"); return
    }
    first.cancel(); second.cancel()
}

@Test func oversizedUnauthenticatedMessageClosesTheConnection() async throws {
    let server = makeServer(.generate(), port: 47920)
    try server.start(); defer { server.stop() }
    let peer = TestPeer(port: 47920)
    peer.sendRaw(Data([0xFF, 0xFF, 0xFF, 0xFF, 1, 2, 3]))
    #expect(await eventually { peer.closed })
    // The slot is free again for a real client.
    let real = TestPeer(port: 47920)
    real.send(ControlMessage.hello(version: protocolVersion, clientNonce: Data(count: 32)).encoded())
    let reply = try #require(await real.next())
    guard case .helloAck = try ControlMessage(decoding: reply) else { Issue.record("expected helloAck"); return }
    real.cancel()
}

@Test func silentConnectionIsDroppedAfterHandshakeTimeout() async throws {
    let server = makeServer(.generate(), port: 47930, timeout: .milliseconds(200))
    try server.start(); defer { server.stop() }
    let idle = TestPeer(port: 47930)
    #expect(await eventually { idle.closed })
}

@Test func serverReportsConnectedStateOnlyAfterAuthentication() async throws {
    let shared = SharedKey.generate()
    let server = makeServer(shared, port: 47940)
    let connected = Flag(), disconnected = Flag()
    server.onStateChange = { $0 ? connected.set() : disconnected.set() }
    try server.start(); defer { server.stop() }
    let peer = TestPeer(port: 47940)
    try? await Task.sleep(for: .milliseconds(150))
    #expect(!connected.isSet)
    _ = try #require(await peer.handshake(shared: shared))
    #expect(await eventually { connected.isSet })
    peer.cancel()
    #expect(await eventually { disconnected.isSet })
}

@Test func keyStoreSavesLoadsAndCreates() throws {
    let service = "com.selametsamli.remotemac.tests.\(UUID().uuidString)"
    defer { KeyStore.delete(service: service) }
    #expect(try KeyStore.load(service: service) == nil)
    let created = try KeyStore.loadOrCreate(service: service)
    #expect(try KeyStore.loadOrCreate(service: service) == created)
    let other = SharedKey.generate()
    try KeyStore.save(other, service: service)
    #expect(try KeyStore.load(service: service) == other)
}

@Test func powerGuardHoldAndReleaseAreIdempotent() {
    let guardian = PowerGuard()
    guardian.hold(); guardian.hold(); #expect(guardian.isHolding)
    guardian.release(); guardian.release(); #expect(!guardian.isHolding)
}

@Test func silentClientIsDroppedAndItsHeldKeysReleased() async {
    let h = SessionHarness(idleTimeout: .milliseconds(200))
    await h.handshake()
    await h.send(.key(code: 55, down: true, flags: 0x10_0000))
    #expect(await eventually { h.ended.isSet })
    #expect(h.sink.calls.last == .key(55, false, 0))
    #expect(h.channel.closed)
}

@Test func pingsKeepAnIdleSessionAlive() async {
    let h = SessionHarness(idleTimeout: .milliseconds(300))
    await h.handshake()
    for i in 0..<12 {
        await h.send(.ping(clientTime: UInt64(i)))
        try? await Task.sleep(for: .milliseconds(60))
    }
    #expect(!h.ended.isSet)
    await h.session.connectionClosed()
}

@Test func refusedAdmissionSendsBusyOnlyAfterAValidProof() async {
    let h = SessionHarness(admit: { false })
    await h.handshake()
    #expect(h.received() == [.bye(.busy)])
    #expect(!h.authenticated.isSet); #expect(h.ended.isSet); #expect(h.channel.closed)
}

@Test func idleStrangersDoNotBlockTheRealClient() async throws {
    let shared = SharedKey.generate()
    let server = makeServer(shared, port: 47900)
    try server.start(); defer { server.stop() }
    let strangers = (0..<12).map { _ in TestPeer(port: 47900) }
    try? await Task.sleep(for: .milliseconds(200))
    let real = TestPeer(port: 47900)
    var crypto = try #require(await real.handshake(shared: shared, welcomed: true))
    real.send(crypto.0.seal(ControlMessage.ping(clientTime: 9).encoded()))
    let reply = try #require(await real.next())
    guard case .pong(clientTime: 9, hostTime: _) = try ControlMessage(decoding: crypto.1.open(reply)) else {
        Issue.record("the real client was not served"); return
    }
    strangers.forEach { $0.cancel() }; real.cancel()
}

@Test func secondServerOnTheSamePortsFailsFastAndFirstKeepsWorking() async throws {
    let shared = SharedKey.generate()
    let first = makeServer(shared, port: 47890)
    try first.start(); defer { first.stop() }
    let second = makeServer(shared, port: 47890)
    let began = Date()
    #expect(throws: HostServerError.self) { try second.start() }
    #expect(Date().timeIntervalSince(began) < 2)
    let peer = TestPeer(port: 47890)
    #expect(await peer.handshake(shared: shared) != nil)
    peer.cancel()
}

@Test func serverCanStartAgainRightAfterStopping() async throws {
    let shared = SharedKey.generate()
    let first = makeServer(shared, port: 47880)
    try first.start()
    first.stop()
    let second = makeServer(shared, port: 47880)
    try second.start(); defer { second.stop() }
    let peer = TestPeer(port: 47880)
    #expect(await peer.handshake(shared: shared) != nil)
    peer.cancel()
}
