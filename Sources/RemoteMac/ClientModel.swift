import AppKit
import CoreMedia
import RemoteClientCore
import RemoteKit
import RemoteUI
import SwiftUI

/// Builds sample buffers on the transport's queue and counts frames.
private final class FramePipeline: @unchecked Sendable {
    private var builder = HEVCSampleBuilder()
    private let lock = NSLock()
    private var count = 0

    func sample(for frame: EncodedFrame) -> CMSampleBuffer? {
        lock.lock(); count += 1; lock.unlock()
        return try? builder.sampleBuffer(for: frame)
    }

    func takeCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = count
        count = 0
        return n
    }
}

@MainActor
final class ClientModel: ObservableObject {
    enum Screen: Equatable {
        case connect, connecting, awaitingApproval(String), session, reconnecting, ended(String)
        /// Waiting for a Mac reached through the account to answer; carries who was asked.
        case asking(String)
    }

    /// Where the key of the Mac last connected to is kept.
    static let keychainService = "com.selametsamli.remotemac.client"
    private static let hostDefaultsKey = "host"

    /// The optional account; connecting with a key works the same without it.
    let account = MacIdentity.account

    /// A pairing link pasted into either field fills both.
    @Published var host: String { didSet { if host != oldValue { takeLink(from: host) } } }
    @Published var keyText: String { didSet { if keyText != oldValue { takeLink(from: keyText) } } }
    @Published private(set) var screen = Screen.connect
    @Published private(set) var formError: String?
    @Published private(set) var framesPerSecond = 0
    @Published private(set) var latencyMs: Double?
    /// The Mac's displays, when it has more than one, and the one being shown.
    @Published private(set) var displays: [DisplayInfo] = []
    @Published private(set) var shownDisplay: UInt32 = 0

    func show(display id: UInt32) {
        guard id != shownDisplay else { return }
        transport?.send(.selectDisplay(id))
    }

    /// Blacks out the Mac's own screens while this session lasts. Off again with every new session.
    @Published var curtainOn = false {
        didSet { if curtainOn != oldValue { transport?.send(.curtain(enabled: curtainOn)) } }
    }
    /// Whether the Mac's sound plays here; remembered between sessions.
    @Published var soundOn: Bool = (UserDefaults.standard.object(forKey: "audio.enabled") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(soundOn, forKey: "audio.enabled")
            transport?.setAudio(enabled: soundOn)
            if !soundOn { player.stop() }
        }
    }
    private let player = AudioPlayer()
    /// What the stream favours; remembered, and applied at once during a session.
    @Published var quality = StreamQuality.stored {
        didSet {
            StreamQuality.stored = quality
            transport?.setQuality(quality)
        }
    }
    /// How busy the other Mac is, as it last reported.
    @Published private(set) var hostStatus: HostStatus?
    @Published private(set) var pictureSize: PixelSize?

    let view = VideoDisplayView(frame: .zero)
    private var transport: ClientTransport?
    private var pipeline = FramePipeline()
    private var statsTimer: Timer?
    private var clipboard: ClipboardSync?
    private var reconnect = ReconnectPolicy()
    private var retry: Task<Void, Never>?
    private let shortcutTap = SystemShortcutTap()

    init() {
        host = Demo.on ? "" : UserDefaults.standard.string(forKey: Self.hostDefaultsKey) ?? ""
        keyText = Demo.on ? "" : (try? KeyStore.load(service: Self.keychainService))?.displayString ?? ""
        view.onDrawableSizeChange = { [weak self] size in
            self?.transport?.configure(width: size.width, height: size.height, fps: 60)
        }
        view.onControl = { [weak self] message in
            // A paste on the other Mac must find what was just copied here, so share before the key.
            self?.shareClipboard()
            self?.transport?.send(message)
        }
        view.onInput = { [weak self] in self?.transport?.sendInput($0) }
        view.onNeedsKeyframe = { [weak self] in self?.transport?.send(.requestKeyframe) }
        shortcutTap.onKey = { [weak self] message in
            self?.shareClipboard()
            self?.transport?.send(message)
        }
        // Keys released after focus has moved away never reach this app, so let go of them now.
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in
                    guard let self else { return }
                    if let window = note.object as? NSWindow, window !== self.view.window { return }
                    self.transport?.releaseHeldInput()
                }
            }
        }
        shortcutTap.isActive = { [weak self] in
            guard let self else { return false }
            return self.screen == .session && self.view.window?.isKeyWindow == true && self.view.window?.firstResponder === self.view
        }
    }

    var canConnect: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty && !keyText.trimmingCharacters(in: .whitespaces).isEmpty }
    /// True when system shortcuts such as Command-Tab reach the other Mac.
    var capturesSystemShortcuts: Bool { shortcutTap.isInstalled }

    func connect() {
        reconnect.reset()
        open()
    }

    /// Splits a pasted pairing link (either form, alone or inside a message) into the Mac's name and key.
    private func takeLink(from text: String) {
        guard text.contains("pair"), let code = PairingCode(findingIn: text) else { return }
        apply(code)
    }

    private func apply(_ code: PairingCode) {
        // The name survives a change of address; the relay still finds the Mac when it is on another network.
        host = code.name
        keyText = code.key.displayString
        formError = nil
    }

    /// A pairing link opened on this Mac, from a browser, a message or the `open` command: connect to it,
    /// unless a session is already running.
    func open(link url: URL) {
        guard let code = PairingCode(url: url) else { return }
        switch screen {
        case .connect, .ended:
            apply(code)
            connect()
        default:
            apply(code)
        }
    }

    // MARK: - Connecting through the account

    private var asking: Task<Void, Never>?
    /// What the connect fields held before a one-session visit; set only during such a visit.
    private var beforeGuest: (host: String, key: String)?

    private func leaveGuestVisit() {
        guard let beforeGuest else { return }
        host = beforeGuest.host
        keyText = beforeGuest.key
        self.beforeGuest = nil
    }

    /// Asks the person with this address to let this Mac in; on a yes, connects with what their Mac sent.
    func ask(email: String) {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { return }
        ask(.email(email), label: email)
    }

    /// Asks one of the Macs on this account.
    func ask(device: AccountDevice) { ask(.device(device.id), label: device.name) }

    private func ask(_ target: RequestTarget, label email: String) {
        guard let token = account.token else { return }
        guard let device = try? DeviceKeyStore.loadOrCreate(service: MacIdentity.keychainService) else {
            formError = L("This Mac's identity couldn't be saved to the Keychain")
            return
        }
        formError = nil
        screen = .asking(email)
        asking?.cancel()
        asking = Task { [weak self] in
            let outcome = await IntroductionRequester(device: device).ask(token: token, target: target)
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .granted(let grant, _):
                // A Mac that said yes for one session is not kept: the fields go back afterwards.
                if grant.once { self.beforeGuest = (self.host, self.keyText) }
                self.host = grant.code.name
                self.keyText = grant.code.key.displayString
                self.connect()
            case .cancelled: break
            case .denied: self.askFailed(L("\(email) declined the request."))
            case .unanswered: self.askFailed(L("\(email) didn't answer. Their Mac must be on, with Remote Mac running and signed in."))
            case .failed(.tooMany): self.askFailed(L("Too many requests were sent to this person. Try again in a while."))
            case .failed(.unreachable): self.askFailed(L("Couldn't reach the server. Check your internet connection."))
            case .failed(.signedOut):
                await self.account.refresh()
                self.askFailed(L("You've been signed out. Sign in again."))
            case .failed: self.askFailed(L("The request couldn't be sent. Try again shortly."))
            }
        }
    }

    func cancelAsking() {
        asking?.cancel()
        if case .asking = screen { screen = .connect }
    }

    private func askFailed(_ words: String) {
        formError = words
        screen = .connect
    }

    /// Whether the attempt in progress goes through the relay.
    private var viaRelay = false

    private func open(viaRelay: Bool = false) {
        self.viaRelay = viaRelay
        let name = host.trimmingCharacters(in: .whitespaces)
        guard let key = try? SharedKey(displayString: keyText) else {
            formError = L("The key is missing or mistyped")
            return
        }
        formError = nil
        if beforeGuest == nil {
            UserDefaults.standard.set(name, forKey: Self.hostDefaultsKey)
            try? KeyStore.save(key, service: Self.keychainService)
        }

        let pipeline = FramePipeline()
        self.pipeline = pipeline
        // This Mac's own identity; the other Mac asks for approval the first time it sees it.
        guard let device = try? DeviceKeyStore.loadOrCreate(service: MacIdentity.keychainService) else {
            formError = L("This Mac's identity couldn't be saved to the Keychain")
            return
        }
        let transport = ClientTransport(host: name, shared: key, device: device,
                                        deviceName: Host.current().localizedName ?? "Mac",
                                        connectTimeout: viaRelay ? 7 : 5, relay: viaRelay ? .standard : nil)
        let view = self.view
        transport.onFrame = { [weak transport] frame in
            guard let sample = pipeline.sample(for: frame) else { return }
            DispatchQueue.main.async {
                view.enqueue(sample)
                transport?.frameDisplayed(captureTime: frame.captureTime)
            }
        }
        transport.onState = { [weak self, weak transport] state in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.apply(state)
            }
        }
        // Only what is copied from now on is shared, in both directions.
        let clipboard = ClipboardSync(board: SystemPasteboard())
        self.clipboard = clipboard
        transport.onClipboard = { clipboard.receive($0) }
        transport.onDisplays = { [weak self, weak transport] list, selected in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.displays = list
                self.shownDisplay = selected
            }
        }
        transport.onWorkFinished = { WorkNotice.shared.post(seconds: $0) }
        transport.setQuality(quality)
        transport.setAudio(enabled: soundOn)
        transport.onAudio = { [player] in player.play($0) }
        transport.onHostStatus = { [weak self, weak transport] status in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.hostStatus = status
            }
        }
        self.transport = transport
        if screen != .reconnecting { screen = .connecting }
        view.flush()
        // The video view joins the window only once the stream starts, and the stream starts only
        // once a size has been asked for. So ask for the window's size now; the view asks again
        // with its exact size when it appears.
        let size = initialPixelSize()
        transport.configure(width: size.width, height: size.height, fps: 60)
        transport.connect()
        shortcutTap.installIfPermitted()
        startStats()
    }

    private func initialPixelSize() -> PixelSize {
        let drawable = view.drawablePixelSize
        if drawable.width > 0, drawable.height > 0 { return drawable }
        let window = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
        if let content = window?.contentView {
            let size = content.convertToBacking(content.bounds).size
            if size.width > 0, size.height > 0 { return PixelSize(width: Int(size.width), height: Int(size.height)) }
        }
        let screen = NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let frame = screen?.frame.size ?? CGSize(width: 1280, height: 800)
        return PixelSize(width: Int(frame.width * scale), height: Int(frame.height * scale))
    }

    private func apply(_ state: ClientState) {
        switch state {
        case .connecting:
            break
        case let .awaitingApproval(code):
            screen = .awaitingApproval(code)
        case .connected:
            if case .awaitingApproval = screen { screen = .connecting }
        case let .streaming(size):
            pictureSize = size
            view.pictureSize = size
            reconnect.streamed()
            screen = .session
            view.window?.makeFirstResponder(view)
        case let .ended(message):
            stop()
            // Not on the same network as the Mac: the relay is the other way to it.
            if message == ClientTransport.unreachableMessage, !viaRelay { return open(viaRelay: true) }
            // A session that lost the network comes back by itself; anything the Mac decided is final.
            guard let delay = reconnect.nextDelay(afterEnd: message) else {
                screen = .ended(message)
                return
            }
            screen = .reconnecting
            retry = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.screen == .reconnecting else { return }
                self.open()
            }
        }
    }

    func disconnect() {
        retry?.cancel()
        reconnect.reset()
        transport?.disconnect()
        stop()
        leaveGuestVisit()
        screen = .connect
    }

    func giveUp() {
        retry?.cancel()
        reconnect.reset()
        leaveGuestVisit()
        screen = .connect
    }

    private func shareClipboard() {
        guard screen == .session, let text = clipboard?.poll() else { return }
        transport?.send(.clipboard(text))
    }

    private func stop() {
        transport = nil
        player.stop()
        clipboard = nil
        statsTimer?.invalidate()
        statsTimer = nil
        framesPerSecond = 0
        latencyMs = nil
        hostStatus = nil
        curtainOn = false
        displays = []
        pictureSize = nil
        view.flush()
    }

    private func startStats() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.framesPerSecond = self.pipeline.takeCount()
                self.shareClipboard()
                self.latencyMs = self.transport?.latency.p50Ms
            }
        }
    }

    func toggleFullScreen() { view.window?.toggleFullScreen(nil) }
}
