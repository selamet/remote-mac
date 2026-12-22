import Foundation
import Network
import RemoteKit

public enum ClientState: Equatable, Sendable {
    case connecting
    /// A new device: the person at the Mac has to allow it. Both screens show this code.
    case awaitingApproval(code: String)
    /// Authenticated; no picture yet.
    case connected
    /// The size of the picture the host is sending.
    case streaming(PixelSize)
    /// Over, with a sentence to show the user.
    case ended(String)
}

/// The client's side of one session: handshake, control messages, video in, input out.
/// Callbacks arrive on a private queue.
public final class ClientTransport: @unchecked Sendable {
    public static var unreachableMessage: String { L("Can't reach the Mac") }
    public static var lostMessage: String { L("Connection lost") }
    /// Said by the relay: the Mac is not waiting there (off, asleep, or Remote Mac is not running).
    public static var offlineMessage: String { L("The Mac is offline right now") }

    public static func message(for reason: ByeReason) -> String {
        switch reason {
        case .userQuit: return L("Session closed")
        case .busy: return L("Another device is connected")
        case .captureStopped: return L("The Mac's screen stopped")
        case .authFailed: return L("Wrong key")
        case .protocolError: return L("Versions don't match")
        case .denied: return L("The connection wasn't allowed on the Mac")
        case .approvalExpired: return L("The approval timed out")
        }
    }

    public var onFrame: (@Sendable (EncodedFrame) -> Void)?
    public var onState: (@Sendable (ClientState) -> Void)?
    /// Text copied on the Mac during the session.
    public var onClipboard: (@Sendable (String) -> Void)?
    /// After a click: whether focus on the Mac is now on a place to type.
    public var onTextFocus: (@Sendable (Bool) -> Void)?
    /// The Mac's open apps, in answer to `.requestApps`.
    public var onApps: (@Sendable ([AppInfo]) -> Void)?
    /// A long, heavy job on the Mac has finished; the value is how many seconds it took.
    public var onWorkFinished: (@Sendable (Int) -> Void)?
    /// The Mac's displays and the one being shown; only sent when there is more than one.
    public var onDisplays: (@Sendable ([DisplayInfo], UInt32) -> Void)?
    /// The Mac's sound, one packet at a time, in order.
    public var onAudio: (@Sendable (AudioPacket) -> Void)?
    /// How busy the Mac is, every few seconds.
    public var onHostStatus: (@Sendable (HostStatus) -> Void)?

    private enum Phase { case idle, awaitingAck, awaitingWelcome, ready, ended }

    private let host: String
    private let shared: SharedKey
    private let device: DeviceKey
    private let deviceName: String
    private let controlPort: UInt16
    private let mediaPort: UInt16
    private let connectTimeout: TimeInterval
    private let idleTimeout: TimeInterval
    /// Set when the Mac is reached through the relay instead of directly.
    private let relay: RelayRoute?
    private var relayGreeting: RelayGreeting?
    private var relayToken: Data?
    private let queue = DispatchQueue(label: "remotemac.client", qos: .userInteractive)

    private var phase = Phase.idle
    private var control: NWConnection?
    private var media: NWConnection?
    private var framer = MessageFramer()
    private var clientNonce = Data()
    private var controlSealer: PacketSealer?
    private var controlOpener: PacketOpener?
    private var mediaSealer: PacketSealer?
    private var mediaOpener: PacketOpener?
    private var reassembler = Reassembler()
    private var wanted: (width: UInt16, height: UInt16, fps: UInt8)?
    private var quality = StreamQuality.balanced
    /// What the Mac was last told; it starts every session on balanced.
    private var announcedQuality = StreamQuality.balanced
    private var audioWanted = false
    /// What the Mac was last told; it starts every session silent.
    private var audioAnnounced = false
    private var lastAudio: UInt32 = 0
    private var hostConfirmed = false
    private var approvalCode = ""
    private var approvalPending = false
    private var videoSeen = false
    private var timer: DispatchSourceTimer?
    private var ticks = 0
    private var lastHeard = DispatchTime.now()
    private var held = HeldInput()

    private let meterLock = NSLock()
    private var meter = LatencyMeter()

    public init(host: String, shared: SharedKey, device: DeviceKey, deviceName: String, controlPort: UInt16 = 47800, mediaPort: UInt16 = 47801, connectTimeout: TimeInterval = 5,
                idleTimeout: TimeInterval = 5, relay: RelayRoute? = nil) {
        self.relay = relay
        self.host = host
        self.shared = shared
        self.device = device
        self.deviceName = String(deviceName.prefix(40))
        self.controlPort = controlPort
        self.mediaPort = mediaPort
        self.connectTimeout = connectTimeout
        self.idleTimeout = idleTimeout
    }

    public var latency: LatencyMeter { meterLock.lock(); defer { meterLock.unlock() }; return meter }

    /// Call when a frame has reached the screen, with the frame's capture time.
    public func frameDisplayed(captureTime: UInt64) {
        let now = Self.now()
        meterLock.lock(); meter.displayed(captureTime: captureTime, clientNow: now); meterLock.unlock()
    }

    /// Whether the Mac's sound is wanted. May be called before `connect` and at any time during a session.
    public func setAudio(enabled: Bool) {
        queue.async {
            guard enabled != self.audioWanted else { return }
            self.audioWanted = enabled
            if self.hostConfirmed, self.phase == .ready {
                self.audioAnnounced = enabled
                self.sendSealed(.audio(enabled: enabled))
            }
        }
    }

    /// What the stream should favour. May be called before `connect` and at any time during a session.
    public func setQuality(_ quality: StreamQuality) {
        queue.async {
            guard quality != self.quality else { return }
            self.quality = quality
            if self.hostConfirmed, self.phase == .ready {
                self.announcedQuality = quality
                self.sendSealed(.quality(quality))
            }
        }
    }

    /// The picture size wanted, in pixels. May be called before `connect` and again on every resize.
    public func configure(width: Int, height: Int, fps: Int) {
        queue.async {
            self.wanted = (UInt16(clamping: width), UInt16(clamping: height), UInt8(clamping: fps))
            if self.hostConfirmed { self.sendConfigure() }
        }
    }

    public func connect() {
        queue.async {
            guard self.phase == .idle, let port = NWEndpoint.Port(rawValue: self.relay?.tcpPort ?? self.controlPort) else { return }
            self.phase = .awaitingAck
            self.onState?(.connecting)
            let tcp = NWParameters.tcp
            (tcp.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
            let connection = NWConnection(host: NWEndpoint.Host(self.relay?.host ?? self.host), port: port, using: tcp)
            self.control = connection
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    var generator = SystemRandomNumberGenerator()
                    self.clientNonce = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
                    if self.relay != nil {
                        // The relay answers first; the hello goes out once it has joined us to the Mac.
                        self.relayGreeting = RelayGreeting()
                        connection.send(content: RelayWire.preamble(role: .client, id: RelayWire.id(for: self.shared)), completion: .contentProcessed { _ in })
                    } else {
                        self.sendPlain(.hello(version: protocolVersion, clientNonce: self.clientNonce))
                    }
                    self.receiveControl(connection)
                case .waiting, .failed:
                    self.finish(self.phase == .ready ? Self.lostMessage : Self.unreachableMessage)
                default:
                    break
                }
            }
            connection.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + self.connectTimeout) { [weak self] in
                // Waiting for the person at the Mac may take a while; a host that says nothing may not.
                guard let self, self.phase == .awaitingAck || (self.phase == .awaitingWelcome && !self.approvalPending) else { return }
                self.finish(Self.unreachableMessage)
            }
        }
    }

    /// Ends the session quietly; no `ended` state is reported for a disconnect the user asked for.
    public func disconnect() {
        queue.async {
            guard self.phase != .ended else { return }
            if self.phase == .ready {
                for message in self.held.releaseAll() { self.sendSealed(message) }
                self.sendSealed(.bye(.userQuit))
            } else if self.phase == .awaitingWelcome {
                self.sendSealed(.bye(.userQuit))
            }
            self.teardown()
        }
    }

    /// Keys and buttons go over the reliable connection.
    public func send(_ message: ControlMessage) {
        queue.async {
            guard self.phase == .ready else { return }
            self.held.note(message)
            self.sendSealed(message)
        }
    }

    /// Releases every key and button this client still holds down on the other Mac. Call when
    /// the session view loses focus: the releases would otherwise go to the local system only.
    public func releaseHeldInput() {
        queue.async {
            let releases = self.held.releaseAll()
            guard self.phase == .ready else { return }
            for message in releases { self.sendSealed(message) }
        }
    }

    /// Pointer moves and scrolling go as datagrams; a late one is worthless.
    public func sendInput(_ event: InputEvent) {
        queue.async { self.sendMedia(.input, event.encoded()) }
    }

    // MARK: - Control connection

    private func receiveControl(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self, self.phase != .ended else { return }
            if var data, !data.isEmpty {
                if var greeting = self.relayGreeting {
                    let event = greeting.append(data)
                    self.relayGreeting = greeting
                    switch event {
                    case let .paired(token, rest):
                        self.relayGreeting = nil
                        self.relayToken = token
                        self.sendPlain(.hello(version: protocolVersion, clientNonce: self.clientNonce))
                        data = rest
                    case .offline:
                        return self.finish(Self.offlineMessage)
                    case .invalid:
                        return self.finish(Self.unreachableMessage)
                    case nil:
                        data = Data()
                    }
                }
                guard let payloads = try? self.framer.append(data) else { return self.finish(Self.message(for: .protocolError)) }
                for payload in payloads where self.phase != .ended { self.handleControl(payload) }
            }
            if complete || error != nil {
                return self.finish(self.phase == .ready ? Self.lostMessage : Self.unreachableMessage)
            }
            self.receiveControl(connection)
        }
    }

    private func handleControl(_ payload: Data) {
        switch phase {
        case .awaitingAck:
            guard let message = try? ControlMessage(decoding: payload) else { return finish(Self.message(for: .protocolError)) }
            switch message {
            case let .helloAck(hostNonce, proof):
                let keys = SessionKeys(shared: shared, clientNonce: clientNonce, hostNonce: hostNonce)
                // The host proves it knows the key before we send anything else.
                guard proof == keys.hostProof() else { return finish(Self.message(for: .authFailed)) }
                sendPlain(.clientProof(keys.clientProof()))
                controlSealer = keys.sealer(.clientToHost, control: true)
                controlOpener = keys.opener(.hostToClient, control: true)
                mediaSealer = keys.sealer(.clientToHost)
                mediaOpener = keys.opener(.hostToClient)
                // Say which device this is; the host lets known devices straight in.
                let publicKey = device.publicKey
                approvalCode = keys.approvalCode(devicePublicKey: publicKey)
                let signature = device.sign(keys.deviceTranscript(publicKey: publicKey, name: deviceName))
                phase = .awaitingWelcome
                sendSealed(.identify(publicKey: publicKey, name: deviceName, signature: signature))
            case let .bye(reason):
                finish(Self.message(for: reason))
            default:
                finish(Self.message(for: .protocolError))
            }
        case .awaitingWelcome:
            guard let plain = try? controlOpener?.open(payload), let message = try? ControlMessage(decoding: plain) else {
                if case let .bye(reason)? = try? ControlMessage(decoding: payload) { return finish(Self.message(for: reason)) }
                return finish(Self.message(for: .protocolError))
            }
            switch message {
            case .approvalPending:
                approvalPending = true
                onState?(.awaitingApproval(code: approvalCode))
            case .welcome:
                phase = .ready
                lastHeard = .now()
                onState?(.connected)
                sendSealed(.ping(clientTime: Self.now()))
                startTimer()
            case let .bye(reason):
                finish(Self.message(for: reason))
            default:
                finish(Self.message(for: .protocolError))
            }
        case .ready:
            guard let plain = try? controlOpener?.open(payload), let message = try? ControlMessage(decoding: plain) else {
                if case let .bye(reason)? = try? ControlMessage(decoding: payload) { return finish(Self.message(for: reason)) }
                return finish(Self.message(for: .protocolError))
            }
            lastHeard = .now()
            switch message {
            case let .pong(clientTime, hostTime):
                let now = Self.now()
                meterLock.lock(); meter.pong(clientSent: clientTime, hostTime: hostTime, clientReceived: now); meterLock.unlock()
                if !hostConfirmed {
                    // The host has finished the handshake, so it will accept our datagrams now.
                    hostConfirmed = true
                    openMedia()
                    sendConfigure()
                }
            case let .clipboard(text):
                onClipboard?(text)
            case let .textFocus(onText):
                onTextFocus?(onText)
            case let .hostStatus(status):
                onHostStatus?(status)
            case let .displays(list, selected):
                onDisplays?(list, selected)
            case let .workFinished(seconds):
                onWorkFinished?(Int(seconds))
            case let .apps(list):
                onApps?(list)
            case let .streamInfo(width, height, _, _):
                onState?(.streaming(PixelSize(width: Int(width), height: Int(height))))
            case let .bye(reason):
                finish(Self.message(for: reason))
            default:
                break
            }
        case .idle, .ended:
            break
        }
    }

    private func sendPlain(_ message: ControlMessage) {
        control?.send(content: MessageFramer.frame(message.encoded()), completion: .contentProcessed { _ in })
    }

    private func sendSealed(_ message: ControlMessage) {
        guard var sealer = controlSealer else { return }
        let sealed = sealer.seal(message.encoded())
        controlSealer = sealer
        control?.send(content: MessageFramer.frame(sealed), completion: .contentProcessed { _ in })
    }

    private func sendConfigure() {
        guard phase == .ready, let wanted else { return }
        if audioWanted != audioAnnounced {
            audioAnnounced = audioWanted
            sendSealed(.audio(enabled: audioWanted))
        }
        // The Mac must know the quality before it builds the first stream.
        if quality != announcedQuality {
            announcedQuality = quality
            sendSealed(.quality(quality))
        }
        sendSealed(.configure(width: wanted.width, height: wanted.height, fps: wanted.fps))
    }

    // MARK: - Media

    private func openMedia() {
        guard let port = NWEndpoint.Port(rawValue: relay?.udpPort ?? mediaPort) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(relay?.host ?? host), port: port, using: .udp)
        media = connection
        connection.start(queue: queue)
        register()
        announce()
        receiveMedia(connection)
    }

    /// Tells the relay which address this end's datagrams come from. Nothing to do without one.
    private func register() {
        guard let relayToken, let media else { return }
        media.send(content: RelayWire.registration(role: .client, token: relayToken), completion: .idempotent)
    }

    /// An empty datagram that tells the host where to send video.
    private func announce() {
        sendMedia(.video, Data())
    }

    private func sendMedia(_ kind: MediaKind, _ body: Data) {
        guard phase == .ready, let media, var sealer = mediaSealer else { return }
        let datagram = sealer.seal(MediaPacket.wrap(kind, body))
        mediaSealer = sealer
        media.send(content: datagram, completion: .idempotent)
    }

    private func receiveMedia(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.phase == .ready else { return }
            if let data, !data.isEmpty { self.handleMedia(data) }
            if error != nil { return }
            self.receiveMedia(connection)
        }
    }

    private func handleMedia(_ datagram: Data) {
        guard let plain = try? mediaOpener?.open(datagram), let (kind, body) = try? MediaPacket.unwrap(plain) else { return }
        if kind == .audio {
            // Sound that arrives out of order is worth less than silence.
            guard audioWanted, let packet = try? AudioPacket(decoding: body), packet.number > lastAudio else { return }
            lastAudio = packet.number
            onAudio?(packet)
            return
        }
        guard kind == .video, let packet = try? VideoPacket(decoding: body) else { return }
        videoSeen = true
        lastHeard = .now()
        for output in reassembler.ingest(packet) {
            switch output {
            case let .frame(frame): onFrame?(frame)
            case .needKeyframe: sendSealed(.requestKeyframe)
            }
        }
    }

    // MARK: - Housekeeping

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self, self.phase == .ready else { return }
            self.ticks += 1
            // The host answers a ping every second; a long silence means it is gone, and waiting
            // for TCP to notice would leave a frozen picture on screen for minutes.
            let silence = Double(DispatchTime.now().uptimeNanoseconds - self.lastHeard.uptimeNanoseconds) / 1e9
            if silence > self.idleTimeout { return self.finish(Self.lostMessage) }
            // Until video arrives the announcement may have been lost; after that once a second
            // keeps address translation on the path from forgetting us.
            if !self.videoSeen || self.ticks % 5 == 0 { self.register() }
            if self.hostConfirmed, !self.videoSeen || self.ticks % 5 == 0 { self.announce() }
            if self.ticks % 5 == 0 { self.sendSealed(.ping(clientTime: Self.now())) }
        }
        timer.resume()
        self.timer = timer
    }

    private func finish(_ message: String) {
        guard phase != .ended else { return }
        teardown()
        onState?(.ended(message))
    }

    private func teardown() {
        phase = .ended
        timer?.cancel()
        timer = nil
        if let control {
            control.stateUpdateHandler = nil
            control.send(content: nil, contentContext: .finalMessage, isComplete: true,
                         completion: .contentProcessed { _ in control.cancel() })
        }
        media?.cancel()
        control = nil
        media = nil
    }

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}
