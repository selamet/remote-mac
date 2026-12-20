import AppKit
import ApplicationServices
import CoreGraphics
import RemoteHostCore
import RemoteKit
import ServiceManagement
import SwiftUI

/// State behind the menu bar panel: the server, permissions and the login item.
@MainActor
final class HostModel: ObservableObject {
    static let shared = HostModel()
    static let keychainService = "com.selametsamli.remotemac.host"

    @Published private(set) var connected = false
    @Published private(set) var problem: String?
    @Published private(set) var screenRecordingGranted = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var startsAtLogin = false
    @Published private(set) var key: SharedKey?

    private var server: HostServer?
    private var refreshTimer: Timer?

    private var keyWindow: NSWindow?

    private init() {
        // Without a bundle (swift run) there is no LSUIElement to keep us out of the Dock.
        NSApplication.shared.setActivationPolicy(.accessory)
        requestPermissions()
        refresh()
        startServer()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func startServer() {
        do {
            let key = try KeyStore.loadOrCreate(service: Self.keychainService)
            self.key = key
            let server = HostServer(shared: key)
            server.onStateChange = { [weak self] connected in
                Task { @MainActor in self?.connected = connected }
            }
            try server.start()
            self.server = server
            problem = nil
        } catch is KeyStoreError {
            problem = "Anahtar Keychain'e yazılamadı"
        } catch {
            problem = "47800 ve 47801 numaralı kapılar açılamadı"
        }
    }

    private func requestPermissions() {
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
    }

    func refresh() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        accessibilityGranted = AXIsProcessTrusted()
        startsAtLogin = SMAppService.mainApp.status == .enabled
        if server == nil { startServer() }
    }

    func setStartsAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Girişte başlatma ayarlanamadı"
        }
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }

    func disconnectClient() { server?.disconnectClient() }

    func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    func showKeyWindow() {
        if keyWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: KeyView(model: self)))
            window.title = "Remote Mac anahtarı"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            keyWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        keyWindow?.makeKeyAndOrderFront(nil)
    }

    /// What the QR code carries: where this Mac is and the key.
    var pairingCode: PairingCode? {
        guard let key else { return nil }
        var name = ProcessInfo.processInfo.hostName
        if !name.contains(".") { name += ".local" }
        return PairingCode(name: name, address: Self.localAddress(), key: key)
    }

    /// The IPv4 address of the first active Wi-Fi or Ethernet interface.
    private static func localAddress() -> String? {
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
