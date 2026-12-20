import CoreGraphics
import CoreVideo
import Foundation
import RemoteKit

/// The two connections of one client, as seen by the session. Payloads are already sealed where
/// the protocol calls for it; the channel only frames and sends.
public protocol SessionChannel: AnyObject, Sendable {
    /// Sends one control message payload.
    func sendControl(_ payload: Data)
    /// Sends one media datagram.
    func sendMedia(_ datagram: Data)
    func close()
}

/// Largest plaintext video payload that keeps a sealed datagram within 1200 bytes.
let maxVideoPayload = 1200 - sealOverhead - 1 - VideoPacket.headerSize

/// Seals and sends frames straight from the encoder's callback, without hopping threads.
final class MediaSender: @unchecked Sendable {
    private let lock = NSLock()
    private let channel: SessionChannel
    private var sealer: PacketSealer?
    private var encoder: VideoEncoder?
    private var nextNumber: UInt32 = 1
    // Sound has its own lock: encoding it must never wait for a video frame.
    private let audioLock = NSLock()
    private var audioEnabled = false
    private var audioEncoder: AudioEncoder?
    private var nextAudioNumber: UInt32 = 1

    init(channel: SessionChannel) { self.channel = channel }

    func activate(_ sealer: PacketSealer) { lock.lock(); self.sealer = sealer; lock.unlock() }

    /// Swaps the encoder and returns the previous one.
    func setEncoder(_ new: VideoEncoder?) -> VideoEncoder? {
        lock.lock(); defer { lock.unlock() }
        let old = encoder
        encoder = new
        return old
    }

    func encode(_ buffer: CVPixelBuffer, captureTime: UInt64) {
        lock.lock(); let e = encoder; lock.unlock()
        e?.encode(buffer, captureTime: captureTime)
    }

    func requestKeyframe() {
        lock.lock(); let e = encoder; lock.unlock()
        e?.requestKeyframe()
    }

    func setAudio(enabled: Bool) {
        audioLock.lock()
        audioEnabled = enabled
        // A fresh encoder next time: stale samples from before the pause are not sent.
        if !enabled { audioEncoder = nil }
        audioLock.unlock()
    }

    func sendAudio(_ samples: [Float], captureTime: UInt64) {
        audioLock.lock()
        guard audioEnabled else { audioLock.unlock(); return }
        if audioEncoder == nil { audioEncoder = try? AudioEncoder() }
        let bodies = (audioEncoder?.encode(interleaved: samples) ?? []).map { payload -> Data in
            defer { nextAudioNumber &+= 1 }
            return AudioPacket(number: nextAudioNumber, captureTime: captureTime, payload: payload).encoded()
        }
        audioLock.unlock()
        guard !bodies.isEmpty else { return }
        lock.lock()
        guard var s = sealer else { lock.unlock(); return }
        let datagrams = bodies.map { s.seal(MediaPacket.wrap(.audio, $0)) }
        sealer = s
        lock.unlock()
        for d in datagrams { channel.sendMedia(d) }
    }

    /// Frame numbers are assigned here so they keep rising when the encoder is replaced.
    func send(_ frame: EncodedFrame) {
        lock.lock()
        guard var s = sealer else { lock.unlock(); return }
        var numbered = frame
        numbered.number = nextNumber
        nextNumber &+= 1
        let datagrams = Packetizer.packets(for: numbered, maxPayload: maxVideoPayload)
            .map { s.seal(MediaPacket.wrap(.video, $0.encoded())) }
        sealer = s
        lock.unlock()
        for d in datagrams { channel.sendMedia(d) }
    }
}

/// One client's session: handshake, stream control and input, from first byte to teardown.
public actor HostSession {
    public typealias EncoderFactory = @Sendable (EncoderSettings, @escaping @Sendable (EncodedFrame) -> Void) async throws -> VideoEncoder

    private enum State { case awaitingHello, awaitingProof, awaitingIdentity, awaitingApproval, ready, ended }

    private let shared: SharedKey
    private let frameSource: FrameSource
    private let sink: TrackingInputSink
    private var displayBounds: CGRect
    private let makeEncoder: EncoderFactory
    private let channel: SessionChannel
    private let clock: @Sendable () -> UInt64
    private let reconfigureDebounce: Duration
    private let idleTimeout: Duration
    private let admit: (@Sendable () -> Bool)?
    private let isTrusted: (@Sendable (DeviceInfo) -> Bool)?
    private let approve: (@Sendable (DeviceInfo, String) async -> Bool)?
    private let approvalTimeout: Duration
    private let pasteboard: TextPasteboard?
    private let clipboardInterval: Duration
    private var clipboard: ClipboardSync?
    private var clipboardTask: Task<Void, Never>?
    private let focusProbe: FocusProbe?
    private let focusDelays: [Duration]
    private var focusTask: Task<Void, Never>?
    private let statusSource: HostStatusSource?
    private let statusInterval: Duration
    private var statusTask: Task<Void, Never>?
    private var workWatcher: WorkWatcher
    private let appLister: AppLister?
    private let onAuthenticated: (@Sendable () -> Void)?
    private let onDevice: (@Sendable (DeviceInfo) -> Void)?
    private var device: DeviceInfo?
    private let onEnded: (@Sendable () -> Void)?
    private let sender: MediaSender

    private var state = State.awaitingHello
    private var keys: SessionKeys?
    private var controlSealer: PacketSealer?
    private var controlOpener: PacketOpener?
    private var mediaOpener: PacketOpener?
    private var current: (size: PixelSize, fps: Int, quality: StreamQuality)?
    private var pending: (requested: PixelSize, fps: Int)?
    private var lastRequest: (requested: PixelSize, fps: Int)?
    private var quality = StreamQuality.balanced
    private var curtainDrawn = false
    private var debounceTask: Task<Void, Never>?
    private var applying = false
    private var lastHeard = ContinuousClock.now
    private var watchdog: Task<Void, Never>?
    private var approvalTimer: Task<Void, Never>?
    private var lastPoint: CGPoint

    public init(shared: SharedKey, frameSource: FrameSource, inputSink: InputSink, displayBounds: CGRect,
                makeEncoder: @escaping EncoderFactory, channel: SessionChannel, clock: @escaping @Sendable () -> UInt64,
                reconfigureDebounce: Duration = .milliseconds(200), idleTimeout: Duration = .seconds(5),
                onAuthenticated: (@Sendable () -> Void)? = nil, onEnded: (@Sendable () -> Void)? = nil,
                onDevice: (@Sendable (DeviceInfo) -> Void)? = nil,
                admit: (@Sendable () -> Bool)? = nil,
                isTrusted: (@Sendable (DeviceInfo) -> Bool)? = nil,
                approve: (@Sendable (DeviceInfo, String) async -> Bool)? = nil,
                approvalTimeout: Duration = .seconds(60),
                pasteboard: TextPasteboard? = nil, clipboardInterval: Duration = .milliseconds(500),
                focusProbe: FocusProbe? = nil, focusDelays: [Duration] = [.milliseconds(200), .milliseconds(700)],
                statusSource: HostStatusSource? = nil, statusInterval: Duration = .seconds(2),
                workWatcher: WorkWatcher = WorkWatcher(), appLister: AppLister? = nil) {
        self.shared = shared
        self.frameSource = frameSource
        self.sink = TrackingInputSink(wrapping: inputSink)
        self.displayBounds = displayBounds
        self.makeEncoder = makeEncoder
        self.channel = channel
        self.clock = clock
        self.reconfigureDebounce = reconfigureDebounce
        self.idleTimeout = idleTimeout
        self.admit = admit
        self.isTrusted = isTrusted
        self.approve = approve
        self.approvalTimeout = approvalTimeout
        self.pasteboard = pasteboard
        self.clipboardInterval = clipboardInterval
        self.focusProbe = focusProbe
        self.focusDelays = focusDelays
        self.statusSource = statusSource
        self.statusInterval = statusInterval
        self.workWatcher = workWatcher
        self.appLister = appLister
        self.onAuthenticated = onAuthenticated
        self.onDevice = onDevice
        self.onEnded = onEnded
        self.sender = MediaSender(channel: channel)
        self.lastPoint = CGPoint(x: displayBounds.midX, y: displayBounds.midY)
    }

    public var isAuthenticated: Bool { state == .ready }

    /// False while the client still owes a handshake step, so a stalled stranger can be dropped.
    /// A device waiting for the person at the Mac is not stalling.
    public var isPastHandshake: Bool { state == .ready || state == .awaitingApproval || state == .ended }

    /// One control payload: plaintext until the handshake completes, sealed afterwards.
    public func receiveControl(_ payload: Data) async {
        switch state {
        case .awaitingHello:
            guard case let .hello(version, clientNonce)? = try? ControlMessage(decoding: payload),
                  version == protocolVersion, clientNonce.count == 32 else {
                return await end(plaintextBye: .protocolError)
            }
            var generator = SystemRandomNumberGenerator()
            let hostNonce = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            let keys = SessionKeys(shared: shared, clientNonce: clientNonce, hostNonce: hostNonce)
            self.keys = keys
            state = .awaitingProof
            channel.sendControl(ControlMessage.helloAck(hostNonce: hostNonce, proof: keys.hostProof()).encoded())
        case .awaitingProof:
            guard let keys, case let .clientProof(proof)? = try? ControlMessage(decoding: payload) else {
                return await end(plaintextBye: .protocolError)
            }
            guard Self.constantTimeEqual(proof, keys.clientProof()) else { return await end(plaintextBye: .authFailed) }
            controlSealer = keys.sealer(.hostToClient, control: true)
            controlOpener = keys.opener(.clientToHost, control: true)
            state = .awaitingIdentity
        case .awaitingIdentity:
            guard let keys, let plain = try? controlOpener?.open(payload),
                  case let .identify(publicKey, name, signature)? = try? ControlMessage(decoding: plain) else {
                return await end(bye: .protocolError)
            }
            // The signature covers this session's nonces, so a copied public key is useless.
            guard publicKey.count == 32,
                  DeviceKey.verify(signature: signature, transcript: keys.deviceTranscript(publicKey: publicKey, name: name), publicKey: publicKey) else {
                return await end(bye: .authFailed)
            }
            let device = DeviceInfo(publicKey: publicKey, name: name)
            self.device = device
            if isTrusted?(device) ?? true { return await enter() }
            guard let approve else { return await end(bye: .denied) }
            state = .awaitingApproval
            sendSealed(.approvalPending)
            let code = keys.approvalCode(devicePublicKey: publicKey)
            approvalTimer = Task { [approvalTimeout] in
                try? await Task.sleep(for: approvalTimeout)
                guard !Task.isCancelled else { return }
                await self.approvalExpired()
            }
            // Asked in its own task: the connection must keep being read while the person decides,
            // or a client that gives up would never be noticed.
            Task { await self.resolveApproval(await approve(device, code)) }
        case .awaitingApproval:
            guard let plain = try? controlOpener?.open(payload), let message = try? ControlMessage(decoding: plain) else {
                return await end(bye: .protocolError)
            }
            if case .bye = message { await end(bye: nil) }
        case .ready:
            guard let plain = try? controlOpener?.open(payload), let message = try? ControlMessage(decoding: plain) else {
                return await end(bye: .protocolError)
            }
            lastHeard = .now
            await handle(message)
        case .ended:
            return
        }
    }

    /// The device is known or was just approved: give it the client slot and start the session.
    private func enter() async {
        guard let keys else { return }
        // Only a device that is allowed in is told whether the Mac is free.
        guard admit?() ?? true else { return await end(bye: .busy) }
        mediaOpener = keys.opener(.clientToHost)
        sender.activate(keys.sealer(.hostToClient))
        state = .ready
        sendSealed(.welcome)
        startWatchdog()
        startClipboard()
        startStatus()
        onAuthenticated?()
        if let device { onDevice?(device) }
        Task { await self.announceDisplays(selected: nil) }
    }

    private func perform(_ action: SystemAction) {
        switch action {
        case .apps:
            sink.openApps()
        case .showDesktop:
            // F11, the system's Show Desktop key.
            sink.key(code: 103, down: true, flags: 0)
            sink.key(code: 103, down: false, flags: 0)
        case .notificationCenter:
            // There is no key for it; the clock at the end of the menu bar opens and closes it.
            let clock = CGPoint(x: displayBounds.maxX - 36, y: displayBounds.minY + 12)
            sink.button(index: 0, down: true, at: clock, clicks: 1)
            sink.button(index: 0, down: false, at: clock, clicks: 1)
            sink.pointer(to: lastPoint)
        }
    }

    /// Tells the client which displays there are; with one display there is nothing to choose.
    private func announceDisplays(selected: UInt32?) async {
        let list = await frameSource.displays()
        guard state == .ready, list.count > 1, let shown = selected ?? list.first(where: { $0.info.isMain })?.info.id ?? list.first?.info.id else { return }
        sendSealed(.displays(list.map(\.info), selected: shown))
    }

    private func select(display id: UInt32) async {
        let list = await frameSource.displays()
        guard state == .ready, let chosen = list.first(where: { $0.info.id == id }), chosen.bounds != displayBounds || current == nil else { return }
        // Nothing may stay pressed on the display being left.
        sink.releaseAll(at: lastPoint)
        await frameSource.select(display: id)
        displayBounds = chosen.bounds
        lastPoint = CGPoint(x: chosen.bounds.midX, y: chosen.bounds.midY)
        if current != nil {
            sender.setEncoder(nil)?.invalidate()
            await frameSource.stop()
            current = nil
        }
        guard state == .ready else { return }
        await announceDisplays(selected: id)
        if let lastRequest {
            pending = lastRequest
            scheduleApply()
        }
    }

    /// Tells the client every few seconds how busy this Mac is.
    private func startStatus() {
        guard let statusSource else { return }
        statusTask = Task { [statusInterval] in
            while !Task.isCancelled {
                let status = statusSource.sample()
                await self.report(status)
                try? await Task.sleep(for: statusInterval)
            }
        }
    }

    private func report(_ status: HostStatus) {
        guard state == .ready else { return }
        sendSealed(.hostStatus(status))
        let elapsed = Double(statusInterval.components.seconds) + Double(statusInterval.components.attoseconds) / 1e18
        if let seconds = workWatcher.sample(cpu: status.cpu, after: elapsed) {
            sendSealed(.workFinished(seconds: UInt32(clamping: seconds)))
        }
    }

    /// From here on, text copied on this Mac goes to the client and the other way round.
    private func startClipboard() {
        guard let pasteboard else { return }
        clipboard = ClipboardSync(board: pasteboard)
        clipboardTask = Task { [clipboardInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: clipboardInterval)
                guard !Task.isCancelled else { return }
                await self.shareClipboard()
            }
        }
    }

    private func shareClipboard() {
        guard state == .ready, let text = clipboard?.poll() else { return }
        sendSealed(.clipboard(text))
    }

    /// After a click, tell the client whether focus landed on a place to type, so a touch client
    /// can bring up its keyboard. Focus often moves a moment after the click, hence the second look.
    private func lookAtFocus() {
        guard let focusProbe else { return }
        focusTask?.cancel()
        focusTask = Task { [focusDelays] in
            var reported: Bool?
            var waited = Duration.zero
            for delay in focusDelays {
                try? await Task.sleep(for: delay - waited)
                waited = delay
                guard !Task.isCancelled else { return }
                // The question can take a moment; it must not hold up input.
                let onText = await Task.detached { focusProbe.textFieldFocused() }.value
                guard !Task.isCancelled else { return }
                if onText != reported {
                    reported = onText
                    await self.report(textFocus: onText)
                }
            }
        }
    }

    private func report(textFocus onText: Bool) {
        guard state == .ready else { return }
        sendSealed(.textFocus(onText))
    }

    private func resolveApproval(_ allowed: Bool) async {
        guard state == .awaitingApproval else { return }
        approvalTimer?.cancel()
        if allowed { await enter() } else { await end(bye: .denied) }
    }

    private func approvalExpired() async {
        guard state == .awaitingApproval else { return }
        await end(bye: .approvalExpired)
    }

    /// One datagram from the media port. Returns true when it was authentic and fresh.
    @discardableResult
    public func receiveMedia(_ datagram: Data) async -> Bool {
        guard state == .ready, let plain = try? mediaOpener?.open(datagram) else { return false }
        lastHeard = .now
        guard let (kind, body) = try? MediaPacket.unwrap(plain), kind == .input, let event = try? InputEvent(decoding: body) else {
            return true
        }
        switch event {
        case let .pointer(x, y):
            lastPoint = PointerMapper.point(x: x, y: y, displayBounds: displayBounds)
            sink.pointer(to: lastPoint)
        case let .scroll(dx, dy, phase, momentum):
            sink.scroll(dx: dx, dy: dy, phase: phase, momentum: momentum)
        }
        return true
    }

    /// The person at the Mac ended the session.
    public func disconnect() async {
        await end(bye: .userQuit)
    }

    /// The control connection went away without a goodbye.
    public func connectionClosed() async {
        await end(bye: nil)
    }

    /// A client that loses its network sends no goodbye. It pings every second, so a few seconds
    /// of silence means it is gone and nothing may stay pressed or keep running for it.
    private func startWatchdog() {
        lastHeard = .now
        watchdog = Task { [idleTimeout] in
            while !Task.isCancelled {
                try? await Task.sleep(for: idleTimeout / 4)
                if await self.endIfSilent() { return }
            }
        }
    }

    private func endIfSilent() async -> Bool {
        guard state == .ready else { return true }
        guard ContinuousClock.now - lastHeard > idleTimeout else { return false }
        await end(bye: nil)
        return true
    }

    private func handle(_ message: ControlMessage) async {
        switch message {
        case let .configure(width, height, fps):
            let request = (requested: PixelSize(width: Int(width), height: Int(height)), fps: min(max(Int(fps), 1), 60))
            if current == nil, !applying {
                await apply(request)
            } else {
                // A window being dragged sends many sizes; only the last one is worth a restart.
                pending = request
                scheduleApply()
            }
        case .requestKeyframe:
            sender.requestKeyframe()
        case let .audio(enabled):
            sender.setAudio(enabled: enabled)
        case let .selectDisplay(id):
            await select(display: id)
        case let .curtain(enabled):
            guard enabled != curtainDrawn else { break }
            curtainDrawn = enabled
            await frameSource.setCurtain(enabled)
        case let .quality(chosen):
            guard chosen != quality else { break }
            quality = chosen
            // Rebuild the stream with what was last asked for; before the first request there is nothing to rebuild.
            if let lastRequest {
                pending = lastRequest
                scheduleApply()
            }
        case let .clipboard(text):
            clipboard?.receive(text)
        case let .text(text):
            sink.text(text)
        case let .systemAction(action):
            perform(action)
        case .requestApps:
            if let appLister { sendSealed(.apps(appLister.list())) }
        case let .activateApp(pid):
            // Only something the list offers can be brought forward.
            if let appLister, appLister.list().contains(where: { $0.pid == pid }) { appLister.activate(pid: pid) }
        case let .key(code, down, flags):
            sink.key(code: code, down: down, flags: flags)
        case let .button(index, down, x, y, clicks):
            lastPoint = PointerMapper.point(x: x, y: y, displayBounds: displayBounds)
            sink.button(index: index, down: down, at: lastPoint, clicks: clicks)
            if !down { lookAtFocus() }
        case let .ping(clientTime):
            sendSealed(.pong(clientTime: clientTime, hostTime: clock()))
        case .bye:
            await end(bye: nil)
        case .hello, .helloAck, .clientProof, .identify, .approvalPending, .welcome, .streamInfo, .pong, .textFocus, .hostStatus, .displays, .workFinished, .apps:
            await end(bye: .protocolError)
        }
    }

    private func scheduleApply() {
        debounceTask?.cancel()
        debounceTask = Task { [reconfigureDebounce] in
            try? await Task.sleep(for: reconfigureDebounce)
            guard !Task.isCancelled else { return }
            await self.applyPending()
        }
    }

    private func applyPending() async {
        // A start still in flight keeps the request; try again after another pause.
        if applying, state == .ready, pending != nil { return scheduleApply() }
        guard state == .ready, let request = pending else { return }
        pending = nil
        await apply(request)
    }

    private func apply(_ request: (requested: PixelSize, fps: Int)) async {
        // Starting capture suspends; a second request must not start it again meanwhile.
        applying = true
        defer { applying = false }
        lastRequest = request
        let quality = self.quality
        do {
            let display = try await frameSource.displaySize
            let plan = StreamProfile.plan(display: display, requested: request.requested, fps: request.fps, quality: quality)
            let size = plan.size, fps = plan.fps
            if let current, current.size == size, current.fps == fps, current.quality == quality { return }
            let sender = self.sender
            let encoder = try await makeEncoder(plan.settings) { sender.send($0) }
            if current == nil {
                sender.setEncoder(encoder)?.invalidate()
                try await frameSource.start(size: size, fps: fps) { [weak self] event in
                    switch event {
                    case let .frame(buffer, captureTime): sender.encode(buffer, captureTime: captureTime)
                    case let .audio(samples, captureTime): sender.sendAudio(samples, captureTime: captureTime)
                    case let .stopped(reason): Task { await self?.captureStopped(reason) }
                    }
                }
            } else {
                try await frameSource.reconfigure(size: size, fps: fps)
                sender.setEncoder(encoder)?.invalidate()
            }
            guard state == .ready else {
                sender.setEncoder(nil)?.invalidate()
                await frameSource.stop()
                return
            }
            current = (size, fps, quality)
            sendSealed(.streamInfo(width: UInt16(clamping: size.width), height: UInt16(clamping: size.height),
                                   displayWidth: UInt16(clamping: display.width), displayHeight: UInt16(clamping: display.height)))
        } catch {
            await end(bye: .captureStopped)
        }
    }

    private func captureStopped(_ reason: String) async {
        await end(bye: .captureStopped)
    }

    private func sendSealed(_ message: ControlMessage) {
        guard var sealer = controlSealer else { return }
        channel.sendControl(sealer.seal(message.encoded()))
        controlSealer = sealer
    }

    private func end(plaintextBye reason: ByeReason) async {
        guard state != .ended else { return }
        channel.sendControl(ControlMessage.bye(reason).encoded())
        await end(bye: nil)
    }

    private func end(bye reason: ByeReason?) async {
        guard state != .ended else { return }
        if let reason { sendSealed(.bye(reason)) }
        let wasStreaming = current != nil
        state = .ended
        debounceTask?.cancel()
        watchdog?.cancel()
        approvalTimer?.cancel()
        clipboardTask?.cancel()
        focusTask?.cancel()
        statusTask?.cancel()
        channel.close()
        // Nothing may stay pressed on the Mac after the client is gone.
        sink.releaseAll(at: lastPoint)
        sender.setEncoder(nil)?.invalidate()
        if wasStreaming { await frameSource.stop() }
        // The Mac must never stay black after whoever asked for it is gone.
        if curtainDrawn {
            curtainDrawn = false
            await frameSource.setCurtain(false)
        }
        current = nil
        onEnded?()
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
