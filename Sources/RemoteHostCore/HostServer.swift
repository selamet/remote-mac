import CoreGraphics
import Foundation
import Network
import RemoteKit

public enum HostServerError: Error { case listenerFailed(String) }

/// A new device waiting for the person at the Mac to let it in.
public struct ApprovalRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let device: DeviceInfo
    /// The same four digits the device shows on its own screen.
    public let code: String
}

/// A client's TCP control connection and, once known, its UDP flow.
final class ConnectionChannel: SessionChannel, @unchecked Sendable {
    private let control: NWConnection
    private let lock = NSLock()
    private var media: NWConnection?

    init(control: NWConnection) { self.control = control }

    func setMedia(_ connection: NWConnection) {
        lock.lock(); defer { lock.unlock() }
        if media !== connection { media = connection }
    }

    func isMedia(_ connection: NWConnection) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return media === connection
    }

    func sendControl(_ payload: Data) {
        control.send(content: MessageFramer.frame(payload), completion: .contentProcessed { _ in })
    }

    func sendMedia(_ datagram: Data) {
        lock.lock(); let m = media; lock.unlock()
        m?.send(content: datagram, completion: .idempotent)
    }

    /// Lets queued data (such as a goodbye) go out, then closes.
    func close() {
        let control = self.control
        control.send(content: nil, contentContext: .finalMessage, isComplete: true,
                     completion: .contentProcessed { _ in control.cancel() })
        lock.lock(); let m = media; media = nil; lock.unlock()
        m?.cancel()
    }
}

/// Listens for one client at a time on the control (TCP) and media (UDP) ports.
public final class HostServer: @unchecked Sendable {
    private let shared: SharedKey
    private let controlPort: UInt16
    private let mediaPort: UInt16
    private let makeFrameSource: @Sendable () -> FrameSource
    private let inputSink: InputSink
    private let displayBounds: @Sendable () -> CGRect
    private let handshakeTimeout: Duration
    private let trusted: TrustedDeviceStore?
    private let guests: GuestPasses?
    private let approvalTimeout: Duration
    private let pasteboard: TextPasteboard?
    private let focusProbe: FocusProbe?
    private let statusSource: HostStatusSource?
    private let appLister: AppLister?
    private let queue = DispatchQueue(label: "remotemac.server", qos: .userInteractive)
    private let power = PowerGuard()

    private var controlListener: NWListener?
    private var mediaListener: NWListener?
    private var active: (session: HostSession, channel: ConnectionChannel, id: UUID)?
    /// Every open control connection, authenticated or not, oldest first in `order`.
    private var sessions: [UUID: (session: HostSession, channel: ConnectionChannel)] = [:]
    private var order: [UUID] = []
    private static let maxSessions = 8
    private var waiting: [UUID: (device: DeviceInfo, answer: CheckedContinuation<Bool, Never>)] = [:]

    /// Where this Mac waits for devices that are not on its network, when it does.
    private var relay: RelayRoute?
    private var relayWaiting: NWConnection?
    private var relayFailures = 0
    private var relayHeard = DispatchTime.now()
    private var relayWatch: DispatchSourceTimer?
    /// Keeps each relayed session's address known to the relay.
    private var relayBeats: [UUID: DispatchSourceTimer] = [:]

    /// Called with true once a client has authenticated and false when its session ends.
    public var onStateChange: (@Sendable (Bool) -> Void)?
    /// The device that was just let in, or nil when its session ended.
    public var onClientChange: (@Sendable (DeviceInfo?) -> Void)?
    /// A device nobody has approved yet is asking to connect. Answer with `answer(_:allow:)`.
    public var onApprovalRequest: (@Sendable (ApprovalRequest) -> Void)?
    /// The request was answered, timed out, or the device went away.
    public var onApprovalClosed: (@Sendable (UUID) -> Void)?

    public init(shared: SharedKey, controlPort: UInt16 = 47800, mediaPort: UInt16 = 47801,
                frameSource: @escaping @Sendable () -> FrameSource = { ScreenFrameSource() },
                inputSink: InputSink = CGEventInputSink(),
                displayBounds: @escaping @Sendable () -> CGRect = { CGDisplayBounds(CGMainDisplayID()) },
                handshakeTimeout: Duration = .seconds(5),
                trusted: TrustedDeviceStore? = nil, guests: GuestPasses? = nil, approvalTimeout: Duration = .seconds(60),
                pasteboard: TextPasteboard? = nil, focusProbe: FocusProbe? = nil,
                statusSource: HostStatusSource? = nil, appLister: AppLister? = nil) {
        self.shared = shared
        self.controlPort = controlPort
        self.mediaPort = mediaPort
        self.makeFrameSource = frameSource
        self.inputSink = inputSink
        self.displayBounds = displayBounds
        self.handshakeTimeout = handshakeTimeout
        self.trusted = trusted
        self.guests = guests
        self.approvalTimeout = approvalTimeout
        self.pasteboard = pasteboard
        self.focusProbe = focusProbe
        self.statusSource = statusSource
        self.appLister = appLister
    }

    /// Returns once both ports are listening, or throws (for example when a port is taken).
    /// Ports released a moment ago can still look taken, so a busy port is tried a few times.
    public func start() throws {
        var lastError: Error = HostServerError.listenerFailed("not started")
        for attempt in 0..<4 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.25) }
            do { return try startOnce() } catch { lastError = error }
        }
        throw lastError
    }

    private func startOnce() throws {
        let tcp = NWParameters.tcp
        (tcp.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        tcp.allowLocalEndpointReuse = true
        let udp = NWParameters.udp
        udp.allowLocalEndpointReuse = true
        guard let cPort = NWEndpoint.Port(rawValue: controlPort), let mPort = NWEndpoint.Port(rawValue: mediaPort) else {
            throw HostServerError.listenerFailed("bad port")
        }
        let control = try NWListener(using: tcp, on: cPort)
        let media = try NWListener(using: udp, on: mPort)
        control.newConnectionHandler = { [weak self] in self?.acceptControl($0) }
        media.newConnectionHandler = { [weak self] in self?.acceptMedia($0) }

        let ready = DispatchSemaphore(value: 0)
        let failure = FailureBox()
        for listener in [control, media] {
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: ready.signal()
                case let .failed(error), let .waiting(error): failure.set("\(error)"); ready.signal()
                default: break
                }
            }
            listener.start(queue: queue)
        }
        for _ in 0..<2 where ready.wait(timeout: .now() + 3) == .timedOut { failure.set("timed out") }
        if let message = failure.value {
            Self.close([control, media])
            throw HostServerError.listenerFailed(message)
        }
        queue.sync { controlListener = control; mediaListener = media }
    }

    /// Cancels listeners and waits (briefly) until their ports are free again.
    private static func close(_ listeners: [NWListener]) {
        let done = DispatchSemaphore(value: 0)
        for listener in listeners {
            listener.stateUpdateHandler = { if case .cancelled = $0 { done.signal() } }
            listener.cancel()
        }
        for _ in listeners { _ = done.wait(timeout: .now() + 1) }
    }

    public func stop() {
        let (listeners, open): ([NWListener], [HostSession]) = queue.sync {
            let listeners = [controlListener, mediaListener].compactMap { $0 }
            controlListener = nil; mediaListener = nil
            // Nobody can answer once the server is gone, so every waiting device is refused now.
            for (id, entry) in waiting {
                entry.answer.resume(returning: false)
                onApprovalClosed?(id)
            }
            waiting.removeAll()
            relay = nil
            relayWatch?.cancel(); relayWatch = nil
            relayWaiting?.cancel(); relayWaiting = nil
            return (listeners, sessions.values.map(\.session))
        }
        Self.close(listeners)
        for session in open { Task { await session.connectionClosed() } }
    }

    /// Ends the current client's session, if there is one. The server keeps listening.
    public func disconnectClient() {
        let current = queue.sync { active }
        if let current { Task { await current.session.disconnect() } }
    }

    private func acceptControl(_ connection: NWConnection) {
        connection.start(queue: queue)
        adopt(connection, initial: Data(), relayToken: nil)
    }

    /// Takes a control connection, however it got here, and runs a session on it. `initial` is
    /// what was already read from it; a relayed connection also gets its media path set up.
    private func adopt(_ connection: NWConnection, initial: Data, relayToken: Data?) {
        // Anyone may knock, but strangers never hold the client slot, and when too many are
        // waiting the oldest one makes room: a real client finishes its handshake in milliseconds.
        if order.count >= Self.maxSessions, let oldest = order.first(where: { $0 != active?.id }), let entry = sessions[oldest] {
            forget(oldest)
            Task { await entry.session.connectionClosed() }
        }
        let id = UUID()
        let channel = ConnectionChannel(control: connection)
        let power = self.power
        let session = HostSession(
            shared: shared, frameSource: makeFrameSource(), inputSink: inputSink, displayBounds: displayBounds(),
            makeEncoder: { try await VideoEncoder.create(settings: $0, output: $1) }, channel: channel,
            clock: { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) },
            onAuthenticated: { [weak self] in
                power.hold()
                self?.onStateChange?(true)
            },
            onEnded: { [weak self] in self?.sessionEnded(id) },
            onDevice: { [weak self, guests] device in
                guests?.sessionBegan(device.publicKey)
                self?.onClientChange?(device)
            },
            admit: { [weak self] in self?.admit(id) ?? false },
            // Without a store every device that knows the key is let in (used by tests only).
            isTrusted: { [trusted, guests] device in
                // A guest pass stands in for trust for one session and is never written down.
                (trusted?.contains(device.publicKey) ?? true) || (guests?.allows(device.publicKey) ?? false)
            },
            approve: { [weak self] device, code in await self?.askForApproval(id, device, code) ?? false },
            approvalTimeout: approvalTimeout, pasteboard: pasteboard, focusProbe: focusProbe, statusSource: statusSource, appLister: appLister)
        sessions[id] = (session, channel)
        order.append(id)
        if let relayToken, let relay { openRelayMedia(id, session, channel, token: relayToken, route: relay) }

        let (chunks, feed) = AsyncStream<Data?>.makeStream()
        Task {
            var framer = MessageFramer()
            for await chunk in chunks {
                guard let chunk, let payloads = try? framer.append(chunk) else {
                    // Closed, or a length no honest client would send.
                    await session.connectionClosed()
                    break
                }
                for payload in payloads { await session.receiveControl(payload) }
            }
        }
        if !initial.isEmpty { feed.yield(initial) }
        receiveControl(connection, feed)

        let timeout = handshakeTimeout.components
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(timeout.seconds) * 1_000_000_000 + Int(timeout.attoseconds / 1_000_000_000))) {
            Task { if await !session.isPastHandshake { await session.connectionClosed() } }
        }
    }

    /// Allows or refuses a waiting device. An allowed device is remembered.
    public func answer(_ id: UUID, allow: Bool) {
        queue.async { [weak self] in
            guard let self, let entry = self.waiting.removeValue(forKey: id) else { return }
            if allow { self.trusted?.add(entry.device) }
            entry.answer.resume(returning: allow)
            self.onApprovalClosed?(id)
        }
    }

    private func askForApproval(_ id: UUID, _ device: DeviceInfo, _ code: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, self.sessions[id] != nil else { return continuation.resume(returning: false) }
                self.waiting[id] = (device, continuation)
                self.onApprovalRequest?(ApprovalRequest(id: id, device: device, code: code))
            }
        }
    }

    /// Gives the single client slot to a session that has just proved it knows the key.
    private func admit(_ id: UUID) -> Bool {
        queue.sync {
            guard active == nil, let entry = sessions[id] else { return false }
            active = (entry.session, entry.channel, id)
            return true
        }
    }

    private func forget(_ id: UUID) {
        relayBeats.removeValue(forKey: id)?.cancel()
        sessions[id] = nil
        order.removeAll { $0 == id }
    }

    private func receiveControl(_ connection: NWConnection, _ feed: AsyncStream<Data?>.Continuation) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            if let data, !data.isEmpty { feed.yield(data) }
            if complete || error != nil {
                feed.yield(nil)
                feed.finish()
                return
            }
            self?.receiveControl(connection, feed)
        }
    }

    private func sessionEnded(_ id: UUID) {
        queue.async { [weak self] in
            guard let self else { return }
            self.forget(id)
            if let entry = self.waiting.removeValue(forKey: id) {
                entry.answer.resume(returning: false)
                self.onApprovalClosed?(id)
            }
            guard let active = self.active, active.id == id else { return }
            self.active = nil
            self.power.release()
            self.onStateChange?(false)
            self.guests?.sessionEnded()
            self.onClientChange?(nil)
        }
    }

    // MARK: - Relay

    /// Starts waiting at the relay, so a device anywhere can reach this Mac. Call after `start()`.
    /// The wait is kept up for as long as the server runs: after each session, and after any loss.
    public func attachRelay(_ route: RelayRoute) {
        queue.async { [weak self] in
            guard let self, self.controlListener != nil else { return }
            self.relay = route
            self.relayHeard = .now()
            let watch = DispatchSource.makeTimerSource(queue: self.queue)
            watch.schedule(deadline: .now() + 30, repeating: 30)
            watch.setEventHandler { [weak self] in
                // The relay pings a waiting Mac every 20 seconds; silence means the path died quietly.
                guard let self, let waiting = self.relayWaiting else { return }
                if Double(DispatchTime.now().uptimeNanoseconds - self.relayHeard.uptimeNanoseconds) / 1e9 > 75 { self.relayLost(waiting) }
            }
            watch.resume()
            self.relayWatch?.cancel()
            self.relayWatch = watch
            self.openRelay()
        }
    }

    private func openRelay() {
        guard let relay, relayWaiting == nil, let port = NWEndpoint.Port(rawValue: relay.tcpPort) else { return }
        let tcp = NWParameters.tcp
        if let options = tcp.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            options.noDelay = true
            options.enableKeepalive = true
            options.keepaliveIdle = 30
            options.keepaliveInterval = 10
            options.keepaliveCount = 3
        }
        let connection = NWConnection(host: NWEndpoint.Host(relay.host), port: port, using: tcp)
        relayWaiting = connection
        relayHeard = .now()
        let greeting = GreetingBox()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.relayWaiting === connection else { return }
            switch state {
            case .ready:
                connection.send(content: RelayWire.preamble(role: .host, id: RelayWire.id(for: self.shared)), completion: .contentProcessed { _ in })
                self.readRelayGreeting(connection, greeting)
            case .failed, .waiting:
                self.relayLost(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func readRelayGreeting(_ connection: NWConnection, _ greeting: GreetingBox) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, self.relayWaiting === connection else { return }
            if let data, !data.isEmpty {
                self.relayHeard = .now()
                switch greeting.value.append(data) {
                case let .paired(token, rest):
                    // This connection is a client's now; another one takes its place in the wait.
                    self.relayWaiting = nil
                    self.relayFailures = 0
                    connection.stateUpdateHandler = nil
                    self.adopt(connection, initial: rest, relayToken: token)
                    self.openRelay()
                    return
                case .offline, .invalid:
                    return self.relayLost(connection)
                case nil:
                    self.relayFailures = 0
                }
            }
            if complete || error != nil { return self.relayLost(connection) }
            self.readRelayGreeting(connection, greeting)
        }
    }

    /// Tries again, a little later each time, for as long as the server runs.
    private func relayLost(_ connection: NWConnection) {
        guard relayWaiting === connection else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        relayWaiting = nil
        relayFailures += 1
        let delay = min(30.0, pow(2.0, Double(min(relayFailures, 5))))
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.openRelay() }
    }

    private func openRelayMedia(_ id: UUID, _ session: HostSession, _ channel: ConnectionChannel, token: Data, route: RelayRoute) {
        guard let port = NWEndpoint.Port(rawValue: route.udpPort) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(route.host), port: port, using: .udp)
        connection.start(queue: queue)
        // The path is the relay's and nobody else's, so it is used from the start.
        channel.setMedia(connection)
        let registration = RelayWire.registration(role: .host, token: token)
        connection.send(content: registration, completion: .idempotent)
        let beat = DispatchSource.makeTimerSource(queue: queue)
        beat.schedule(deadline: .now() + .milliseconds(300), repeating: 2)
        beat.setEventHandler { connection.send(content: registration, completion: .idempotent) }
        beat.resume()
        relayBeats[id] = beat

        let (datagrams, feed) = AsyncStream<Data>.makeStream()
        Task { for await datagram in datagrams { _ = await session.receiveMedia(datagram) } }
        receiveMedia(connection, feed)
    }

    private func acceptMedia(_ connection: NWConnection) {
        connection.start(queue: queue)
        let (datagrams, feed) = AsyncStream<Data>.makeStream()
        Task { [weak self] in
            for await datagram in datagrams {
                guard let self, let current = self.queue.sync(execute: { self.active }) else { connection.cancel(); break }
                if await current.session.receiveMedia(datagram) {
                    // The first authentic datagram tells us where to send video.
                    current.channel.setMedia(connection)
                } else if !current.channel.isMedia(connection) {
                    connection.cancel()
                    break
                }
            }
        }
        receiveMedia(connection, feed)
    }

    private func receiveMedia(_ connection: NWConnection, _ feed: AsyncStream<Data>.Continuation) {
        connection.receiveMessage { [weak self] data, _, _, error in
            if let data, !data.isEmpty { feed.yield(data) }
            if error != nil { feed.finish(); return }
            self?.receiveMedia(connection, feed)
        }
    }
}

private final class GreetingBox: @unchecked Sendable { var value = RelayGreeting() }

private final class FailureBox: @unchecked Sendable {
    private let lock = NSLock(); private var message: String?
    func set(_ m: String) { lock.lock(); if message == nil { message = m }; lock.unlock() }
    var value: String? { lock.lock(); defer { lock.unlock() }; return message }
}
