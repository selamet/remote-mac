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
    var screens: [HostDisplay] = []
    private var chosen: UInt32?
    var starts: [(PixelSize, Int)] { lock.lock(); defer { lock.unlock() }; return _starts }
    var reconfigures: [(PixelSize, Int)] { lock.lock(); defer { lock.unlock() }; return _reconfigures }
    var stops: Int { lock.lock(); defer { lock.unlock() }; return _stops }

    var displaySize: PixelSize {
        get async throws {
            guard let screen = screens.first(where: { $0.info.id == chosen }) ?? screens.first(where: { $0.info.isMain }) else { return display }
            return PixelSize(width: Int(screen.info.width), height: Int(screen.info.height))
        }
    }
    func displays() async -> [HostDisplay] { screens }
    private var _curtains: [Bool] = []
    var curtains: [Bool] { lock.lock(); defer { lock.unlock() }; return _curtains }
    func setCurtain(_ on: Bool) async { record(on) }
    private func record(_ on: Bool) { lock.lock(); _curtains.append(on); lock.unlock() }
    func select(display id: UInt32) async { chosen = id }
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

final class Asked: @unchecked Sendable {
    private let lock = NSLock(); private var items: [(DeviceInfo, String)] = []
    func add(_ device: DeviceInfo, _ code: String) { lock.lock(); items.append((device, code)); lock.unlock() }
    var all: [(DeviceInfo, String)] { lock.lock(); defer { lock.unlock() }; return items }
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
    let device: DeviceKey
    /// What the host asked the person at the Mac, in order.
    let asked = Asked()
    var keys: SessionKeys!
    var controlSealer: PacketSealer!, controlOpener: PacketOpener!, mediaSealer: PacketSealer!, mediaOpener: PacketOpener!
    private var cursor = 0
    /// Without a trusted list every device is let in, and the tests skip over its welcome.
    private let skipsWelcome: Bool

    /// `trusted` nil lets every device in; otherwise only those keys are known and the rest wait
    /// for `answer`, which stands in for the person at the Mac.
    init(debounce: Duration = .milliseconds(100), idleTimeout: Duration = .seconds(30), admit: (@Sendable () -> Bool)? = nil,
         pasteboard: TextPasteboard? = nil, focusProbe: FocusProbe? = nil, statusSource: HostStatusSource? = nil, workWatcher: WorkWatcher = WorkWatcher(), appLister: AppLister? = nil, device: DeviceKey = DeviceKey(), trusted: [Data]? = nil, answer: (@Sendable () async -> Bool)? = nil, approvalTimeout: Duration = .seconds(60)) {
        self.device = device
        skipsWelcome = trusted == nil
        let ended = self.ended, authenticated = self.authenticated, asked = self.asked
        session = HostSession(shared: shared, frameSource: source, inputSink: sink,
                              displayBounds: CGRect(x: 0, y: 0, width: 1280, height: 720),
                              makeEncoder: { try await VideoEncoder.create(settings: $0, output: $1) },
                              channel: channel, clock: { 777 }, reconfigureDebounce: debounce, idleTimeout: idleTimeout,
                              onAuthenticated: { authenticated.set() }, onEnded: { ended.set() }, admit: admit,
                              isTrusted: trusted.map { keys in { keys.contains($0.publicKey) } },
                              approve: answer.map { answer in { device, code in asked.add(device, code); return await answer() } },
                              approvalTimeout: approvalTimeout,
                              pasteboard: pasteboard, clipboardInterval: .milliseconds(20),
                              focusProbe: focusProbe, focusDelays: [.milliseconds(20), .milliseconds(80)],
                              statusSource: statusSource, statusInterval: .milliseconds(30), workWatcher: workWatcher, appLister: appLister)
    }

    /// Returns false when the host did not answer hello with a valid helloAck.
    @discardableResult
    func handshake(clientKey: SharedKey? = nil, version: UInt16 = protocolVersion, identify: Bool = true,
                   signWith: DeviceKey? = nil, name: String = "Test iPhone") async -> Bool {
        await session.receiveControl(ControlMessage.hello(version: version, clientNonce: clientNonce).encoded())
        guard let first = channel.controls.first, case let .helloAck(hostNonce, proof)? = try? ControlMessage(decoding: first) else { return false }
        cursor = 1
        keys = SessionKeys(shared: clientKey ?? shared, clientNonce: clientNonce, hostNonce: hostNonce)
        controlSealer = keys.sealer(.clientToHost, control: true); controlOpener = keys.opener(.hostToClient, control: true)
        mediaSealer = keys.sealer(.clientToHost); mediaOpener = keys.opener(.hostToClient)
        await session.receiveControl(ControlMessage.clientProof(keys.clientProof()).encoded())
        if identify {
            let signature = (signWith ?? device).sign(keys.deviceTranscript(publicKey: device.publicKey, name: name))
            await send(.identify(publicKey: device.publicKey, name: name, signature: signature))
            let all = channel.controls
            // Peek with a copy: opening for real would make the next read look like a replay.
            var probe = controlOpener!
            if skipsWelcome, cursor < all.count, (try? probe.open(all[cursor])).flatMap({ try? ControlMessage(decoding: $0) }) == .welcome {
                cursor += 1
            }
        }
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
    /// `welcomed` also waits for the host's welcome and takes it off the queue.
    func handshake(shared: SharedKey, device: DeviceKey = DeviceKey(), welcomed: Bool = false) async -> (PacketSealer, PacketOpener)? {
        let nonce = Data(repeating: 0x11, count: 32)
        send(ControlMessage.hello(version: protocolVersion, clientNonce: nonce).encoded())
        guard let reply = await next(), case let .helloAck(hostNonce, _)? = try? ControlMessage(decoding: reply) else { return nil }
        let keys = SessionKeys(shared: shared, clientNonce: nonce, hostNonce: hostNonce)
        send(ControlMessage.clientProof(keys.clientProof()).encoded())
        var sealer = keys.sealer(.clientToHost, control: true)
        let signature = device.sign(keys.deviceTranscript(publicKey: device.publicKey, name: "Test peer"))
        send(sealer.seal(ControlMessage.identify(publicKey: device.publicKey, name: "Test peer", signature: signature).encoded()))
        var opener = keys.opener(.hostToClient, control: true)
        if welcomed {
            guard let reply = await next(), (try? opener.open(reply)).flatMap({ try? ControlMessage(decoding: $0) }) == .welcome else { return nil }
        }
        return (sealer, opener)
    }
}
