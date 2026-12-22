import AppKit
import RemoteKit
import RemoteUI
import SwiftUI

/// One app for both sides. Its window connects to other Macs; with sharing turned on it also lets this
/// Mac be controlled, and shows that in the menu bar.
@main
struct RemoteMacApp: App {
    @StateObject private var client = ClientModel()
    @StateObject private var host = HostModel.shared
    @ObservedObject private var language = AppLanguage.shared

    init() {
        // Without a bundle (swift run) the process would not get a Dock icon or focus.
        NSApplication.shared.setActivationPolicy(.regular)
        AppUpdates.shared.start()
    }

    var body: some Scene {
        Window("Remote Mac", id: "main") {
            RootView(model: client, host: host)
                .frame(minWidth: 900, minHeight: 620)
                // Everything is drawn again in the new language when it is changed.
                .id(language.code)
                .environment(\.locale, language.locale)
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        // Started by `remote-mac` from a terminal: no window, only the menu bar icon while sharing.
        .defaultLaunchBehavior(Launch.background ? .suppressed : .presented)
        // A pairing link brings this window forward, opening it if it was closed.
        .handlesExternalEvents(matching: ["pair"])

        MenuBarExtra(isInserted: Binding(get: { host.sharing }, set: { _ in })) {
            HostPanel(model: host).id(language.code)
        } label: {
            Image(nsImage: host.connected ? MenuBarIcon.connected : MenuBarIcon.image)
                .accessibilityLabel(host.connected ? L("Remote Mac, a device is connected") : "Remote Mac")
        }
        .menuBarExtraStyle(.window)
    }
}

/// How the app was started.
enum Launch {
    /// `remote-mac` starts the app with `-background YES`.
    static let background = UserDefaults.standard.bool(forKey: "background")
}

/// `open -a "Remote Mac" --args -demo YES` shows the app with made-up details and touches nothing real:
/// no key, account or address of this Mac appears, and nothing listens. For the pictures on the site.
enum Demo {
    static let on = UserDefaults.standard.bool(forKey: "demo")
    static let key = try? SharedKey(raw: Data((0..<32).map { UInt8(($0 * 37 + 11) % 256) }))
}

/// Who this Mac is, whichever side of the app is in use: one signing key and one account.
@MainActor
enum MacIdentity {
    /// The name the earlier, separate sharing app kept these under, so a Mac set up with it stays the same device.
    static let keychainService = "com.selametsamli.remotemac.host"

    static let account: AccountModel = {
        let key = (try? DeviceKeyStore.loadOrCreate(service: keychainService))?.publicKey ?? Data()
        return AccountModel(
            device: .init(name: Host.current().localizedName ?? "Mac", kind: .mac, key: key),
            storage: Demo.on ? .init(load: { nil }, save: { _ in }, delete: {}) : .keychain(service: keychainService))
    }()
}
