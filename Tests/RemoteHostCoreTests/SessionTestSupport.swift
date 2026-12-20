import CoreGraphics
import CoreVideo
import Foundation
import Network
import RemoteKit
@testable import RemoteHostCore

final class FakeFrameSource: FrameSource, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (FrameSourceEvent) -> Void)?
    private var _starts: [(PixelSize, Int)] = [], _reconfigures: [(PixelSize, Int)] = [], _stops = 0
    var display = PixelSize(width: 1280, height: 720)
    var starts: [(PixelSize, Int)] { lock.lock(); defer { lock.unlock() }; return _starts }
    var reconfigures: [(PixelSize, Int)] { lock.lock(); defer { lock.unlock() }; return _reconfigures }
    var stops: Int { lock.lock(); defer { lock.unlock() }; return _stops }

    var displaySize: PixelSize { get async throws { display } }
    func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws {
        lock.lock(); _starts.append((size, fps)); self.handler = handler; lock.unlock()
    }
    func reconfigure(size: PixelSize, fps: Int) async throws { lock.lock(); _reconfigures.append((size, fps)); lock.unlock() }
    func stop() async { lock.lock(); _stops += 1; handler = nil; lock.unlock() }
    func emit(_ event: FrameSourceEvent) { lock.lock(); let h = handler; lock.unlock(); h?(event) }
}

final class RecordingChannel: SessionChannel, @unchecked Sendable {
    private let lock = NSLock(); private var _controls: [Data] = [], _medias: [Data] = [], _closed = false
    var controls: [Data] { lock.lock(); defer { lock.unlock() }; return _controls }
    var medias: [Data] { lock.lock(); defer { lock.unlock() }; return _medias }
    var closed: Bool { lock.lock(); defer { lock.unlock() }; return _closed }
    func sendControl(_ payload: Data) { lock.lock(); _controls.append(payload); lock.unlock() }
    func sendMedia(_ datagram: Data) { lock.lock(); _medias.append(datagram); lock.unlock() }
    func close() { lock.lock(); _closed = true; lock.unlock() }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock(); private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

func eventually(_ seconds: Double = 3, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}

/// The client half of the protocol, driven by hand against a `HostSession`.
final class SessionHarness {
    let shared = try! SharedKey(raw: Data(repeating: 5, count: 32))
    let source = FakeFrameSource()
    let sink = RecordingSink()
    let channel = RecordingChannel()
    let ended = Flag(), authenticated = Flag()
    let session: HostSession
    let clientNonce = Data(repeating: 0xAA, count: 32)
    var keys: SessionKeys!
    var controlSealer: PacketSealer!, controlOpener: PacketOpener!, mediaSealer: PacketSealer!, mediaOpener: PacketOpener!
    private var cursor = 0

    init(debounce: Duration = .milliseconds(100), idleTimeout: Duration = .seconds(30), admit: (@Sendable () -> Bool)? = nil) {
        let ended = self.ended, authenticated = self.authenticated
        session = HostSession(shared: shared, frameSource: source, inputSink: sink,
                              displayBounds: CGRect(x: 0, y: 0, width: 1280, height: 720),
                              makeEncoder: { try await VideoEncoder.create(settings: $0, output: $1) },
                              channel: channel, clock: { 777 }, reconfigureDebounce: debounce, idleTimeout: idleTimeout,
                              onAuthenticated: { authenticated.set() }, onEnded: { ended.set() }, admit: admit)
    }

    /// Returns false when the host did not answer hello with a valid helloAck.
    @discardableResult
    func handshake(clientKey: SharedKey? = nil, version: UInt16 = protocolVersion) async -> Bool {
        await session.receiveControl(ControlMessage.hello(version: version, clientNonce: clientNonce).encoded())
        guard let first = channel.controls.first, case let .helloAck(hostNonce, proof)? = try? ControlMessage(decoding: first) else { return false }
        cursor = 1
        keys = SessionKeys(shared: clientKey ?? shared, clientNonce: clientNonce, hostNonce: hostNonce)
        controlSealer = keys.sealer(.clientToHost, control: true); controlOpener = keys.opener(.hostToClient, control: true)
        mediaSealer = keys.sealer(.clientToHost); mediaOpener = keys.opener(.hostToClient)
        await session.receiveControl(ControlMessage.clientProof(keys.clientProof()).encoded())
        return proof == SessionKeys(shared: shared, clientNonce: clientNonce, hostNonce: hostNonce).hostProof()
    }

    func send(_ m: ControlMessage) async { await session.receiveControl(controlSealer.seal(m.encoded())) }

    @discardableResult
    func sendInput(_ e: InputEvent) async -> Data {
        let d = mediaSealer.seal(MediaPacket.wrap(.input, e.encoded()))
        _ = await session.receiveMedia(d)
        return d
    }

    /// Sealed control messages the host has sent since the last call.
    func received() -> [ControlMessage] {
        let all = channel.controls
        defer { cursor = all.count }
        return all[min(cursor, all.count)...].compactMap { (try? controlOpener.open($0)).flatMap { try? ControlMessage(decoding: $0) } }
    }

    /// Plaintext control messages (those sent before the handshake completed).
    func plaintext() -> [ControlMessage] { channel.controls.compactMap { try? ControlMessage(decoding: $0) } }
}

/// A raw TCP client for exercising `HostServer`.
final class TestPeer: @unchecked Sendable {
    private let connection: NWConnection
    private let lock = NSLock(); private var framer = MessageFramer(); private var payloads: [Data] = []; private var _closed = false
    var closed: Bool { lock.lock(); defer { lock.unlock() }; return _closed }

    init(port: UInt16) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .global())
        receive()
    }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            self.lock.lock()
            if let data, let out = try? self.framer.append(data) { self.payloads += out }
            if complete || error != nil { self._closed = true }
            let done = self._closed
            self.lock.unlock()
            if !done { self.receive() }
        }
    }
    func send(_ payload: Data) { connection.send(content: MessageFramer.frame(payload), completion: .contentProcessed { _ in }) }
    func sendRaw(_ bytes: Data) { connection.send(content: bytes, completion: .contentProcessed { _ in }) }
    func next(timeout: Double = 3) async -> Data? {
        _ = await eventually(timeout) { self.lock.lock(); defer { self.lock.unlock() }; return !self.payloads.isEmpty }
        lock.lock(); defer { lock.unlock() }
        return payloads.isEmpty ? nil : payloads.removeFirst()
    }
    func cancel() { connection.cancel() }

    /// Completes the handshake and returns the control sealer/opener, or nil if it failed.
    func handshake(shared: SharedKey) async -> (PacketSealer, PacketOpener)? {
        let nonce = Data(repeating: 0x11, count: 32)
        send(ControlMessage.hello(version: protocolVersion, clientNonce: nonce).encoded())
        guard let reply = await next(), case let .helloAck(hostNonce, _)? = try? ControlMessage(decoding: reply) else { return nil }
        let keys = SessionKeys(shared: shared, clientNonce: nonce, hostNonce: hostNonce)
        send(ControlMessage.clientProof(keys.clientProof()).encoded())
        return (keys.sealer(.clientToHost, control: true), keys.opener(.hostToClient, control: true))
    }
}
