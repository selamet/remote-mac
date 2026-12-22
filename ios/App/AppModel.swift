import CoreMedia
import RemoteClientCore
import RemoteKit
import RemoteUI
import SwiftUI
import UIKit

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
final class AppModel: ObservableObject {
    enum Screen: Equatable {
        case welcome, scanning, connecting, awaitingApproval(String), session, reconnecting, ended(String)
        /// Waiting for a Mac reached through the account to answer; carries who was asked.
        case asking(String)
    }

    private static let keychainService = "com.selametsamli.remotemac.ios"
    private static let nameKey = "pairing.name", addressKey = "pairing.address"
    private static let hostsAccount = "pairings"
    /// A new name on purpose: it used to start on, and whoever has the old value never chose it.
    private static let autoKeyboardKey = "keyboard.auto.chosen"
    private static let trackpadKey = "pointer.trackpad"

    @Published private(set) var screen = Screen.welcome
    /// The optional account; nothing else in the app needs it.
    let account: AccountModel = {
        let key = (try? DeviceKeyStore.loadOrCreate(service: AppModel.keychainService))?.publicKey ?? Data()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        return AccountModel(
            device: .init(name: UIDevice.current.name, kind: pad ? .ipad : .iphone, key: key),
            storage: .keychain(service: AppModel.keychainService))
    }()
    /// Every Mac this device has connected to, most recent first.
    @Published private(set) var hosts = SavedHosts()
    var saved: PairingCode? { hosts.all.first?.code }
    /// Where each saved Mac can be reached right now, by its key. Missing while still being found out.
    @Published private(set) var presence: [Data: HostPresence] = [:]
    @Published private(set) var framesPerSecond = 0
    @Published private(set) var latencyMs: Double?
    @Published private(set) var pictureSize: PixelSize?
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
    /// The Mac's open apps, while the app strip is up.
    @Published private(set) var apps: [AppInfo] = []
    @Published private(set) var appsShown = false
    /// The keyboard hides part of the picture and it can be slid by hand.
    @Published private(set) var pictureSlides = false

    func toggleApps() {
        appsShown.toggle()
        if appsShown { transport?.send(.requestApps) }
    }

    func open(app: AppInfo) {
        transport?.send(.activateApp(pid: app.pid))
        appsShown = false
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
    /// How busy the Mac is, as it last reported.
    @Published private(set) var hostStatus: HostStatus?
    /// Modifier keys tapped on the bar, waiting for the next key.
    @Published private(set) var composer = KeyComposer()
    /// The system keyboard is up.
    @Published private(set) var keyboardUp = false
    /// Points of the screen's bottom under a docked keyboard; zero when it is closed, shrunk or floating.
    @Published private(set) var keyboardCover: CGFloat = 0
    /// The key bar is on screen.
    @Published private(set) var keysShown = false {
        // The bar itself covers the bottom of the picture, with or without the keyboard.
        didSet { video.barHeight = keysShown ? 56 : 0 }
    }
    /// Open the keyboard by itself when a text field is tapped on the Mac.
    @Published var autoKeyboard: Bool = UserDefaults.standard.object(forKey: AppModel.autoKeyboardKey) as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(autoKeyboard, forKey: Self.autoKeyboardKey)
            keyboardRule.enabled = autoKeyboard
        video.trackpad = trackpadMode
        }
    }
    private var keyboardRule = KeyboardAutoShow()
    /// The finger steers the pointer like a trackpad instead of touching the screen directly.
    @Published var trackpadMode: Bool = UserDefaults.standard.bool(forKey: AppModel.trackpadKey) {
        didSet {
            UserDefaults.standard.set(trackpadMode, forKey: Self.trackpadKey)
            video.trackpad = trackpadMode
        }
    }

    let video = VideoView()
    private var transport: ClientTransport?
    private var pipeline = FramePipeline()
    private var statsTimer: Timer?
    private var remainingHosts: [String] = []
    /// The last thing to try: not an address, but the relay, for when the Mac is on another network.
    private static let relayMarker = "relay:"
    /// The session in progress goes through the relay.
    @Published private(set) var relayed = false
    private var current: PairingCode?
    private var policy = ReconnectPolicy()
    private var retry: Task<Void, Never>?

    init() {
        if let data = try? KeyStore.loadData(service: Self.keychainService, account: Self.hostsAccount) {
            hosts = SavedHosts(data: data)
        } else if let name = UserDefaults.standard.string(forKey: Self.nameKey),
                  let key = try? KeyStore.load(service: Self.keychainService) {
            // From when only one Mac was remembered.
            hosts.remember(PairingCode(name: name, address: UserDefaults.standard.string(forKey: Self.addressKey), key: key))
            storeHosts()
        }
        video.onPixelSizeChange = { [weak self] size in
            self?.transport?.configure(width: size.width, height: size.height, fps: 60)
        }
        video.onControl = { [weak self] in self?.transport?.send($0) }
        video.onInput = { [weak self] in self?.transport?.sendInput($0) }
        video.onSlideRoomChange = { [weak self] room in
            if self?.pictureSlides != room { self?.pictureSlides = room }
        }
        video.onNeedsKeyframe = { [weak self] in self?.transport?.send(.requestKeyframe) }
        video.onText = { [weak self] in self?.typed($0) }
        video.onKeyboardCoverChange = { [weak self] cover in
            guard let self, self.keyboardCover != cover else { return }
            self.keyboardCover = cover
        }
        video.onKeyboardChange = { [weak self] up in
            guard let self else { return }
            self.keyboardUp = up
            if !up { self.keyboardRule.keyboardClosed() }
        }
        keyboardRule.enabled = autoKeyboard
        video.onDelete = { [weak self] in self?.press(.delete) }
        #if DEBUG
        // Lets the session screen's layout be looked at without a Mac: launch with -previewSession.
        if ProcessInfo.processInfo.arguments.contains("-previewSession") {
            screen = .session
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.keysShown = true }
        }
        startDemo()
        #endif
    }

    /// A still picture standing in for the Mac's screen in a demo; nil in every real run.
    @Published private(set) var demoPicture: UIImage?
    private var demo = false

    #if DEBUG
    /// For the store pictures (scripts/store-shots.sh). Everything shown is made up and nothing is saved:
    ///   -demo home      two saved Macs on the home screen
    ///   -demo session   a session, over the picture at -demoPicture <path>
    ///   -demo keys      the same with the key bar up
    private func startDemo() {
        guard let kind = UserDefaults.standard.string(forKey: "demo") else { return }
        demo = true
        func key(_ seed: UInt8) -> SharedKey { try! SharedKey(raw: Data((0..<32).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ Int(seed)) })) }
        let mini = PairingCode(name: "mac-mini.local", address: "192.168.1.20", key: key(11))
        let studio = PairingCode(name: "mac-studio.local", address: nil, key: key(97))
        var made = SavedHosts()
        made.remember(studio, at: Date().addingTimeInterval(-2 * 86_400))
        made.noteSession(studio, latencyMs: 38, relayed: true)
        made.remember(mini, at: Date().addingTimeInterval(-1_800))
        made.noteSession(mini, latencyMs: 9, relayed: false)
        hosts = made
        presence = [mini.key.raw: .local, studio.key.raw: .remote]
        guard kind != "home" else { return }
        current = mini
        screen = .session
        latencyMs = 9
        framesPerSecond = 60
        hostStatus = HostStatus(cpu: 23, memory: 48, thermal: 0)
        demoPicture = UserDefaults.standard.string(forKey: "demoPicture").flatMap(UIImage.init(contentsOfFile:))
        if kind == "keys" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.keysShown = true } }
    }
    #endif

    var hostName: String { current?.name ?? lastAsk?.label ?? saved?.name ?? "" }
    /// True when the last attempt never got as far as a session.
    var neverConnected: Bool { current == nil && lastAsk != nil }

    // MARK: - Connecting through the account

    private var asking: Task<Void, Never>?
    private var lastAsk: (target: RequestTarget, label: String)?

    /// Asks the person with this address to let this device in.
    func ask(email: String) {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { return }
        ask(.email(email), label: email)
    }

    /// Asks one of the Macs on this account.
    func ask(device: AccountDevice) { ask(.device(device.id), label: device.name) }

    private func ask(_ target: RequestTarget, label: String) {
        guard let token = account.token,
              let device = try? DeviceKeyStore.loadOrCreate(service: Self.keychainService) else { return }
        forgetSession()
        current = nil
        lastAsk = (target, label)
        screen = .asking(label)
        asking?.cancel()
        asking = Task { [weak self] in
            let outcome = await IntroductionRequester(device: device).ask(token: token, target: target)
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .granted(let grant, _):
                self.lastAsk = nil
                self.connect(to: grant.code, remembering: !grant.once)
            case .cancelled: break
            case .denied: self.screen = .ended(L("Request declined"))
            case .unanswered: self.screen = .ended(L("No answer"))
            case .failed(.tooMany): self.screen = .ended(L("Too many requests sent to this person"))
            case .failed(.unreachable): self.screen = .ended(L("Couldn't reach the server"))
            case .failed(.signedOut):
                await self.account.refresh()
                self.screen = .ended(L("Signed out of the account"))
            case .failed: self.screen = .ended(L("The request couldn't be sent"))
            }
        }
    }

    func startScanning() { screen = .scanning }
    func cancel() {
        asking?.cancel()
        lastAsk = nil
        forgetSession()
        transport?.disconnect()
        stop()
        screen = .welcome
    }

    /// Text from a scanned QR code. Returns false when it is not a Remote Mac code.
    @discardableResult
    func scanned(_ text: String) -> Bool {
        guard screen == .scanning, let code = PairingCode(string: text) else { return false }
        connect(to: code)
        return true
    }

    /// A pairing link opened from outside the app (shared from the Mac, or scanned with the Camera).
    func open(_ url: URL) {
        guard let code = PairingCode(string: url.absoluteString) else { return }
        if screen != .welcome, screen != .scanning {
            transport?.disconnect()
            stop()
        }
        connect(to: code)
    }

    /// Drops a remembered Mac; its code has to be scanned again to come back.
    func forget(_ host: PairingCode) {
        hosts.forget(host)
        storeHosts()
    }

    func connect(toSaved host: PairingCode) { connect(to: host) }

    func rename(_ host: PairingCode, to name: String) {
        hosts.rename(host, to: name)
        storeHosts()
    }

    /// Looks for every saved Mac, on this network and at the relay.
    func refreshPresence() {
        guard !demo else { return }
        for host in hosts.all {
            let code = host.code
            Task { [weak self] in
                let found = await PresenceProbe.check(code)
                await MainActor.run { self?.presence[code.key.raw] = found }
            }
        }
    }

    private func storeHosts() {
        guard !demo else { return }
        try? KeyStore.saveData(hosts.data, service: Self.keychainService, account: Self.hostsAccount)
    }

    func reconnect() {
        if let current { connect(to: current, remembering: !guestSession) } else if let lastAsk { ask(lastAsk.target, label: lastAsk.label) }
    }

    /// `remembering` is false for a Mac that let this device in for one session only.
    func connect(to code: PairingCode, remembering: Bool = true) {
        forgetSession()
        guestSession = !remembering
        current = code
        remainingHosts = code.hosts + [Self.relayMarker]
        screen = .connecting
        tryNextHost()
    }

    private func tryNextHost() {
        guard let code = current, !remainingHosts.isEmpty else { return }
        let host = remainingHosts.removeFirst()
        let pipeline = FramePipeline()
        self.pipeline = pipeline
        // This phone's own identity; the Mac asks for approval the first time it sees it.
        guard let device = try? DeviceKeyStore.loadOrCreate(service: Self.keychainService) else {
            stop()
            screen = .ended(L("This device's identity couldn't be saved"))
            return
        }
        let viaRelay = host == Self.relayMarker
        relayed = viaRelay
        let transport = ClientTransport(host: host, shared: code.key, device: device, deviceName: UIDevice.current.name,
                                        connectTimeout: viaRelay ? 7 : 4, relay: viaRelay ? .standard : nil)
        let video = self.video
        transport.onFrame = { [weak transport] frame in
            guard let sample = pipeline.sample(for: frame) else { return }
            DispatchQueue.main.async {
                video.enqueue(sample)
                transport?.frameDisplayed(captureTime: frame.captureTime)
            }
        }
        transport.onState = { [weak self, weak transport] state in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.apply(state)
            }
        }
        // Text copied on the Mac is ready to paste on the phone.
        transport.onClipboard = { text in
            DispatchQueue.main.async { UIPasteboard.general.string = text }
        }
        transport.onDisplays = { [weak self, weak transport] list, selected in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.displays = list
                self.shownDisplay = selected
            }
        }
        transport.onApps = { [weak self, weak transport] list in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.apps = list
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
        transport.onTextFocus = { [weak self, weak transport] onText in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.focusReported(onText)
            }
        }
        self.transport = transport
        video.flush()
        let size = initialPixelSize()
        transport.configure(width: size.width, height: size.height, fps: 60)
        transport.connect()
        startStats()
    }

    /// The phone is used sideways to watch a Mac, so ask for the screen's long side as the width.
    private func initialPixelSize() -> PixelSize {
        let drawable = video.pixelSize
        if drawable.width > 0, drawable.height > 0 { return drawable }
        let bounds = UIScreen.main.nativeBounds.size
        return PixelSize(width: Int(max(bounds.width, bounds.height)), height: Int(min(bounds.width, bounds.height)))
    }

    private func apply(_ state: ClientState) {
        switch state {
        case .connecting:
            break
        case let .awaitingApproval(code):
            // The Mac answered, so this address works; no need to try the others.
            remainingHosts = []
            screen = .awaitingApproval(code)
        case .connected:
            if case .awaitingApproval = screen { screen = .connecting }
            remember()
        case let .streaming(size):
            pictureSize = size
            video.pictureSize = size
            policy.streamed()
            screen = .session
            // With a real keyboard attached, take its keys at once; no on-screen keyboard comes up.
            if VideoView.hardwareKeyboardAttached {
                DispatchQueue.main.async { [video] in video.setKeyboard(shown: true) }
            }
            UIApplication.shared.isIdleTimerDisabled = true
        case let .ended(message):
            // The address in the code may be stale; the name may still work.
            if screen == .connecting || screen == .reconnecting, message == ClientTransport.unreachableMessage, !remainingHosts.isEmpty {
                transport = nil
        player.stop()
                return tryNextHost()
            }
            stop()
            // A session that lost the network comes back by itself; anything the Mac decided is final.
            guard let delay = policy.nextDelay(afterEnd: message) else {
                screen = .ended(message)
                return
            }
            screen = .reconnecting
            retry = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.retryNow()
            }
        }
    }

    /// True while connected on a permission that ends with the session; such a Mac is not saved.
    private var guestSession = false

    private func remember() {
        guard let current, !guestSession else { return }
        hosts.remember(current)
        storeHosts()
    }

    func disconnect() {
        forgetSession()
        transport?.disconnect()
        stop()
        screen = .welcome
    }

    func giveUp() {
        forgetSession()
        screen = .welcome
    }

    private func forgetSession() {
        keysShown = false
        retry?.cancel()
        policy.reset()
        composer = KeyComposer()
    }

    private func retryNow() {
        guard screen == .reconnecting, transport == nil, let current else { return }
        remainingHosts = current.hosts + [Self.relayMarker]
        tryNextHost()
    }

    /// The app is in front again: do not sit out the rest of a retry delay.
    func becameActive() {
        guard screen == .reconnecting, transport == nil else { return }
        retry?.cancel()
        retryNow()
    }

    // MARK: - Keyboard

    /// The person opens or closes the keys; opening also brings up the keyboard.
    func setKeys(shown: Bool) {
        if shown { keyboardRule.userOpened() }
        keysShown = shown
        video.setKeyboard(shown: shown)
    }

    /// The person toggles only the system keyboard, keeping the key bar.
    func toggleKeyboard() {
        if !keyboardUp { keyboardRule.userOpened() }
        video.setKeyboard(shown: !keyboardUp)
    }

    /// After a tap, the Mac says whether focus landed on a place to type.
    private func focusReported(_ onText: Bool) {
        guard screen == .session else { return }
        switch keyboardRule.focusReported(text: onText, keyboardUp: keyboardUp) {
        case .show:
            keysShown = true
            video.setKeyboard(shown: true)
        case .hide:
            keysShown = false
            video.setKeyboard(shown: false)
        case nil:
            break
        }
    }

    private func send(_ messages: [ControlMessage]) {
        for message in messages { transport?.send(message) }
    }

    func typed(_ text: String) { send(composer.type(text)) }
    func press(_ key: SpecialKey) { send(composer.press(key)) }
    func toggle(_ modifier: KeyModifier) { composer.toggle(modifier) }
    func shortcut(_ modifiers: Set<KeyModifier>, _ key: SpecialKey) { send(composer.shortcut(modifiers, key)) }

    /// Puts the phone's clipboard text on the Mac and pastes it there.
    func pasteFromPhone() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        transport?.send(.clipboard(text))
        shortcut([.command], .code(9))
    }

    func releaseHeldInput() { transport?.releaseHeldInput() }

    private func stop() {
        if let current, let latencyMs {
            hosts.noteSession(current, latencyMs: latencyMs, relayed: relayed)
            storeHosts()
        }
        transport = nil
        player.stop()
        statsTimer?.invalidate()
        statsTimer = nil
        framesPerSecond = 0
        latencyMs = nil
        hostStatus = nil
        apps = []
        appsShown = false
        curtainOn = false
        displays = []
        pictureSize = nil
        video.flush()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func startStats() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.framesPerSecond = self.pipeline.takeCount()
                self.latencyMs = self.transport?.latency.p50Ms
            }
        }
    }
}
