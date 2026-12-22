import UserNotifications
import AppKit
import OSLog
import ApplicationServices
import CoreGraphics
import RemoteHostCore
import RemoteKit
import RemoteUI
import ServiceManagement
import SwiftUI

/// The sharing side of the app: the server, permissions and the login item. Idle until sharing is turned on.
@MainActor
final class HostModel: ObservableObject {
    static let shared = HostModel()
    static let keychainService = "com.selametsamli.remotemac.host"

    /// The optional account; the Mac works the same without it.
    let account = MacIdentity.account

    private static let sharingDefaultsKey = "sharing.enabled"

    /// Whether this Mac lets itself be controlled. Off, nothing listens and the menu bar icon is gone.
    @Published var sharing: Bool {
        didSet {
            guard sharing != oldValue else { return }
            UserDefaults.standard.set(sharing, forKey: Self.sharingDefaultsKey)
            account.device.kind = sharing ? .macHost : .mac
            if !sharing { stopSharing() }
            refresh()
        }
    }

    /// Turns sharing on and shows the tab that walks through the permissions and then the code.
    func startSharing() {
        sharing = true
        showKeyWindow()
    }

    private func stopSharing() {
        server?.stop()
        server = nil
        connected = false
        approvals = []
        approvalWindow?.orderOut(nil)
    }

    @Published private(set) var connected = false
    /// What went wrong, in the app's language.
    @Published private(set) var problem: String?
    /// The same in English, for the log and the `remote-mac` command. Text keys are the English text as written.
    private(set) var problemInEnglish: String? {
        didSet { if let problemInEnglish, problemInEnglish != oldValue { log.error("\(problemInEnglish, privacy: .public)") } }
    }

    private func report(_ text: L10nKey?) {
        problemInEnglish = text?.key
        problem = text.map(L)
    }
    private let log = Logger(subsystem: "com.selametsamli.remotemac.host", category: "host")
    @Published private(set) var screenRecordingGranted = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var startsAtLogin = false
    @Published private(set) var key: SharedKey?
    /// The settings sheet of the main window, shared by both tabs.
    @Published var settingsShown = false

    /// Devices the person at this Mac has allowed; they connect without asking again.
    @Published private(set) var trustedDevices: [TrustedDevice] = []
    /// Who connected and for how long, newest first.
    @Published private(set) var history: [ConnectionRecord] = []
    /// The device controlling this Mac right now.
    @Published private(set) var connectedDevice: String?
    /// When that device got in.
    @Published private(set) var connectedSince: Date?
    private var runningRecord: UUID?
    /// New devices waiting for an answer, oldest first.
    @Published private(set) var approvals: [ApprovalRequest] = []

    private var server: HostServer?
    /// Whether the session server is up and listening.
    var listening: Bool { server != nil }
    /// The `remote-mac` command's way in.
    private var control: HostControl?
    /// Devices let in for one session; forgotten when it ends.
    private let guests = GuestPasses()
    private var responder: IntroductionResponder?
    /// The token and key the responder was started with; a change to either starts a new one.
    private var responderIdentity: String?
    /// The token and kind last told to the account, so it is told once per change.
    private var toldAccount: String?
    /// Devices asking through the account to connect, oldest first.
    @Published private(set) var introductions: [IntroductionPrompt] = []
    private var refreshTimer: Timer?

    private var approvalWindow: NSWindow?
    private let trustedStore: TrustedDeviceStore = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RemoteMac", isDirectory: true)
        return TrustedDeviceStore(url: folder?.appendingPathComponent("trusted-devices.json"))
    }()

    private let historyStore: ConnectionLogStore = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RemoteMac", isDirectory: true)
        return ConnectionLogStore(url: folder?.appendingPathComponent("connections.json"))
    }()

    func clearHistory() { historyStore.clear() }

    private func clientChanged(_ device: DeviceInfo?) {
        if let runningRecord { historyStore.end(runningRecord) }
        runningRecord = device.map { historyStore.begin(device: $0) }
        connectedDevice = device?.name
        connectedSince = device == nil ? nil : Date()
        if let device { announce(device) }
    }

    /// A system notification, so whoever is at the Mac knows it is being controlled.
    private func announce(_ device: DeviceInfo) {
        // Without a bundle (swift run) there is no notification centre to talk to.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Remote Mac"
            content.body = L("\(device.name) connected to this Mac.")
            center.add(UNNotificationRequest(identifier: "client-connected", content: content, trigger: nil))
        }
    }

    private init() {
        // A Mac that was already sharing with the earlier, separate app keeps doing so.
        let trustedFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RemoteMac/trusted-devices.json").path
        sharing = UserDefaults.standard.object(forKey: Self.sharingDefaultsKey) != nil
            ? UserDefaults.standard.bool(forKey: Self.sharingDefaultsKey)
            : (trustedFile.map(FileManager.default.fileExists(atPath:)) ?? false)
        if Demo.on { sharing = true }
        account.device.kind = sharing ? .macHost : .mac
        history = historyStore.all
        historyStore.onChange = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.history = self.historyStore.all
            }
        }
        trustedDevices = trustedStore.all
        trustedStore.onChange = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.trustedDevices = self.trustedStore.all
            }
        }
        refresh()
        if !Demo.on {
            let control = HostControl(model: self)
            control.start()
            self.control = control
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func startServer() {
        do {
            let key = try KeyStore.loadOrCreate(service: Self.keychainService)
            self.key = key
            let server = HostServer(shared: key, trusted: trustedStore, guests: guests, pasteboard: SystemPasteboard(),
                                    focusProbe: AccessibilityFocusProbe(), statusSource: SystemStatusSource(), appLister: WorkspaceAppLister())
            server.onApprovalRequest = { [weak self] request in
                Task { @MainActor in self?.approvalArrived(request) }
            }
            server.onApprovalClosed = { [weak self] id in
                Task { @MainActor in self?.approvalClosed(id) }
            }
            server.onClientChange = { [weak self] device in
                Task { @MainActor in self?.clientChanged(device) }
            }
            server.onStateChange = { [weak self] connected in
                Task { @MainActor in self?.connected = connected }
            }
            try server.start()
            // Devices that are not on this network find the Mac here.
            server.attachRelay(.standard)
            self.server = server
            report(nil)
        } catch is KeyStoreError {
            report(LKey("The key couldn't be written to the Keychain"))
        } catch {
            report(LKey("Ports 47800 and 47801 couldn't be opened"))
        }
    }

    /// Both permissions are in place; without them the app only shows its setup.
    var ready: Bool { screenRecordingGranted && accessibilityGranted }
    /// The person has asked for Screen Recording; macOS applies it only after a restart.
    @Published private(set) var screenRecordingRequested = false

    func requestScreenRecording() {
        screenRecordingRequested = true
        if !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
        refresh()
    }

    func requestAccessibility() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(prompt) { openSettings("Privacy_Accessibility") }
        refresh()
    }

    /// Starts a fresh copy of the app and quits this one, so a new permission takes effect.
    func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    func refresh() {
        if Demo.on {
            screenRecordingGranted = true
            accessibilityGranted = true
            key = Demo.key
            return
        }
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        accessibilityGranted = AXIsProcessTrusted()
        startsAtLogin = SMAppService.mainApp.status == .enabled
        // Nothing listens on the network until the Mac can actually be shown and controlled.
        if sharing, ready, server == nil { startServer() }
        syncAccount()
    }

    func setStartsAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            report(LKey("Couldn't set up starting at login"))
        }
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }

    func disconnectClient() { server?.disconnectClient() }

    /// Throws the key away and makes a new one: every paired device is cut off and has to
    /// scan the new code. For when a code may have been seen by someone else.
    func regenerateKey() {
        server?.stop()
        server = nil
        connected = false
        KeyStore.delete(service: Self.keychainService)
        key = nil
        // A fresh code starts from nothing: every device scans again and is approved again.
        trustedStore.removeAll()
        guests.revokeAll()
        approvals = []
        approvalWindow?.orderOut(nil)
        startServer()
    }

    // MARK: - Approving new devices

    private func approvalArrived(_ request: ApprovalRequest) {
        approvals.append(request)
        showApprovalWindow()
    }

    private func approvalClosed(_ id: UUID) {
        approvals.removeAll { $0.id == id }
        if approvals.isEmpty && introductions.isEmpty { approvalWindow?.orderOut(nil) }
    }

    func answer(_ request: ApprovalRequest, allow: Bool) {
        server?.answer(request.id, allow: allow)
        approvalClosed(request.id)
    }

    /// The device has to be approved again the next time it connects.
    func removeTrusted(_ device: TrustedDevice) {
        trustedStore.remove(device.publicKey)
    }

    /// A small window of its own: the main window may well be closed when a device knocks.
    private func showApprovalWindow() {
        if approvalWindow == nil {
            let hosting = NSHostingController(rootView: ApprovalWindowView(model: self))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Remote Mac"
            window.styleMask = [.titled, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.appearance = NSAppearance(named: .aqua)
            window.level = .floating
            window.isReleasedWhenClosed = false
            approvalWindow = window
        }
        approvalWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        approvalWindow?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        showKeyWindow()
        settingsShown = true
    }

    func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    /// Puts the menu bar panel away. It floats above everything, so a window opened from it would
    /// come up underneath it.
    private func closeMenuPanel() {
        for window in NSApp.windows where window.isVisible && String(describing: type(of: window)).contains("MenuBarExtra") {
            window.close()
        }
    }

    /// Brings the main window forward on its sharing tab.
    func showKeyWindow() {
        closeMenuPanel()
        AppNavigation.shared.tab = .share
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }?.makeKeyAndOrderFront(nil)
    }

    /// What the QR code carries: where this Mac is and the key.
    var pairingCode: PairingCode? {
        if Demo.on { return key.map { PairingCode(name: "mac-mini.local", address: "192.168.1.20", key: $0) } }
        return key.map(Self.pairingCode(for:))
    }

    nonisolated private static func pairingCode(for key: SharedKey) -> PairingCode {
        var name = ProcessInfo.processInfo.hostName
        if !name.contains(".") { name += ".local" }
        return PairingCode(name: name, address: localAddress(), key: key)
    }

    // MARK: - Requests that come through the account

    /// Listens for requests while the Mac is signed in and able to be controlled; stops otherwise.
    /// Called on every refresh, so it follows signing in or out and a renewed code by itself.
    private func syncAccount() {
        guard sharing, ready, let key, let token = account.token else {
            responder?.stop()
            responder = nil
            responderIdentity = nil
            // Signed in but not sharing: the account lists this Mac as one that only connects.
            if let token = account.token, toldAccount != token {
                toldAccount = token
                Task { try? await AccountClient().updateDevice(token: token, name: nil, relayID: nil, kind: .mac) }
            } else if account.token == nil {
                toldAccount = nil
            }
            return
        }
        let identity = token + key.displayString
        guard responderIdentity != identity else { return }
        responder?.stop()
        responderIdentity = identity
        toldAccount = nil
        let client = AccountClient()
        // The account lists this Mac as one that can be controlled, with where it waits at the relay.
        Task { try? await client.updateDevice(token: token, name: nil, relayID: RelayWire.id(for: key), kind: .macHost) }
        let responder = IntroductionResponder(
            service: .init(incoming: { try await client.incoming(token: token, wait: $0) },
                           answer: { try await client.answer(token: token, id: $0, sealed: $1) }),
            code: { Self.pairingCode(for: key) }, trusted: trustedStore, guests: guests)
        responder.onPrompt = { [weak self] prompt in
            Task { @MainActor in
                self?.introductions.append(prompt)
                self?.showApprovalWindow()
            }
        }
        responder.onClosed = { [weak self] id in
            Task { @MainActor in self?.introductionClosed(id) }
        }
        responder.onSignedOut = { [weak self] in
            // Finds out the same thing and forgets the credential.
            Task { @MainActor in await self?.account.refresh() }
        }
        responder.start()
        self.responder = responder
    }

    private func introductionClosed(_ id: String) {
        introductions.removeAll { $0.id == id }
        if approvals.isEmpty && introductions.isEmpty { approvalWindow?.orderOut(nil) }
    }

    /// `once` lets the device in for this session only.
    func answer(_ prompt: IntroductionPrompt, allow: Bool, once: Bool = false) {
        let responder = responder
        Task { await responder?.answer(prompt.id, allow: allow, once: once) }
        introductionClosed(prompt.id)
    }

    /// The IPv4 address of the first active Wi-Fi or Ethernet interface.
    nonisolated private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: String] = [:]
        var cursor = list
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0, entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found[name] = String(cString: host)
            }
        }
        return found.keys.sorted().first.flatMap { found[$0] }
    }

    func copyKey() {
        guard let key else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key.displayString, forType: .string)
    }
}
