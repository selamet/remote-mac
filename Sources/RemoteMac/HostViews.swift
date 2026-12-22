import AppKit
import CoreImage
import RemoteHostCore
import RemoteKit
import RemoteUI
import SwiftUI

/// The solid-ring version of the logo, drawn as a template image so the menu bar tints it.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { rect in
            let u = rect.width / 100
            let ring = NSRect(x: 12 * u, y: rect.midY - 22 * u, width: 76 * u, height: 44 * u)
            let path = NSBezierPath(roundedRect: ring, xRadius: 22 * u, yRadius: 22 * u)
            path.lineWidth = 9 * u
            NSColor.black.setStroke()
            path.stroke()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 37 * u, y: rect.midY - 7 * u, width: 26 * u, height: 14 * u), xRadius: 7 * u, yRadius: 7 * u).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// While a device is connected the mark is filled in, so a glance at the menu bar tells.
    static let connected: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { rect in
            let u = rect.width / 100
            let body = NSRect(x: 8 * u, y: rect.midY - 26 * u, width: 84 * u, height: 52 * u)
            let path = NSBezierPath(roundedRect: body, xRadius: 26 * u, yRadius: 26 * u)
            // The centre pill is cut out of the filled shape.
            path.append(NSBezierPath(roundedRect: NSRect(x: 37 * u, y: rect.midY - 7 * u, width: 26 * u, height: 14 * u), xRadius: 7 * u, yRadius: 7 * u))
            path.windingRule = .evenOdd
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

struct HostPanel: View {
    @ObservedObject var model: HostModel
    @Environment(\.openWindow) private var openWindow

    /// The main window may have been closed; the panel is the way back to it.
    private func showWindow() {
        openWindow(id: "main")
        model.showKeyWindow()
    }

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    LogoMark().frame(width: 34, height: 34)
                    Text("Remote Mac").font(Theme.display(17, .bold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Spacer()
                    HeaderIconButton(symbol: "gearshape.fill", label: L("Settings")) { openWindow(id: "main"); model.showSettings() }
                }

                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if model.ready, let code = model.pairingCode {
                    if model.connected {
                        SessionCard(device: model.connectedDevice ?? L("A device"), since: model.connectedSince ?? Date(), name: code.name, address: code.address, side: 200)
                    } else {
                        PairingCard(code: code.string, name: code.name, address: code.address, connected: false, qrSide: 200)
                    }
                    HStack(spacing: 8) {
                        if model.connected {
                            Button { model.disconnectClient() } label: { Label(L("Disconnect"), systemImage: "xmark.circle") }
                                .buttonStyle(TileButtonStyle(primary: true))
                            Button { showWindow() } label: { Label(L("Open window"), systemImage: "macwindow") }
                                .buttonStyle(TileButtonStyle(primary: false))
                        } else {
                            Button { showWindow() } label: { Label(L("Open window"), systemImage: "macwindow") }
                                .buttonStyle(TileButtonStyle(primary: true))
                            if let url = code.webURL {
                                ShareLink(item: url) { Label(L("Share"), systemImage: "square.and.arrow.up") }
                                    .buttonStyle(TileButtonStyle(primary: false))
                            }
                        }
                    }
                } else {
                    SoftCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("Setup isn't finished")).font(Theme.display(15, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                            Text(L("Once the two permissions are in place, this Mac will be ready to connect to."))
                                .font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            CheckRow(L("Screen Recording"), done: model.screenRecordingGranted)
                            CheckRow(L("Accessibility"), done: model.accessibilityGranted)
                        }
                    }
                    HStack(spacing: 8) {
                        Button { showWindow() } label: { Label(L("Continue setup"), systemImage: "arrow.right") }
                            .buttonStyle(TileButtonStyle(primary: true))
                        Button { NSApp.terminate(nil) } label: { Label(L("Quit"), systemImage: "power") }
                            .buttonStyle(TileButtonStyle(primary: false))
                    }
                }
                PoweredBy()
            }
            .padding(18)
        }
        .frame(width: 340)
        .onAppear { model.refresh() }
    }
}

/// The sharing tab: setup until both permissions are granted, the pairing code after.
struct MainView: View {
    @ObservedObject var model: HostModel
    @State private var started = false
    @State private var copied = false

    private var grantedCount: Int { (model.screenRecordingGranted ? 1 : 0) + (model.accessibilityGranted ? 1 : 0) }

    var body: some View {
        ZStack {
            SoftBackground()
            if model.ready {
                pairing.padding(.horizontal, 56).transition(.opacity)
            } else {
                setup.frame(width: 400).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: grantedCount)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: started)
        // Fills the window, title bar area included; the window itself sets the size.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 12) }
        .ignoresSafeArea()
    }

    // MARK: Setup, one permission at a time

    @ViewBuilder
    private var setup: some View {
        if !started && grantedCount == 0 {
            step(symbol: "hand.wave.fill", title: L("Hello!"),
                 body: L("To let you use this Mac from your phone or another Mac, I need two small permissions. It won't take a minute, promise."),
                 note: nil, action: L("Let's start")) { started = true }
        } else if !model.screenRecordingGranted {
            if model.screenRecordingRequested {
                step(symbol: "arrow.clockwise", title: L("Almost there"),
                     body: L("In System Settings, turn on the switch next to “Remote Mac”. macOS only counts this permission once the app is reopened; if you've turned it on, restart me."),
                     note: L("If Settings didn't open: Privacy & Security → Screen & System Audio Recording"),
                     action: L("Restart")) { model.relaunch() }
            } else {
                step(symbol: "display", title: L("First I need to see your screen"),
                     body: L("I send your screen only to the device you connect from, end-to-end encrypted. It goes nowhere else and is stored nowhere."),
                     note: L("Step 1: Screen Recording permission"), action: L("Allow")) { model.requestScreenRecording() }
            }
        } else {
            step(symbol: "keyboard.fill", title: L("Now the keyboard and mouse"),
                 body: L("Needed so I can pass what you tap or type on your phone to this Mac. I touch nothing while you're not connected."),
                 note: L("Step 2: Accessibility permission. Once you turn the switch on, this moves along by itself."),
                 action: L("Allow")) { model.requestAccessibility() }
        }
    }

    private func step(symbol: String, title: String, body: String, note: String?, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            StepBadge(symbol: symbol).frame(width: 96, height: 96).riseIn()
            Eyebrow(L("Setup · \(grantedCount) / 2"))
            Text(title).font(Theme.display(26, .bold)).tracking(-0.8).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            SoftCard(padding: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(body).font(Theme.font(15)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if let note { Text(note).font(Theme.font(12, .medium)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action, action: perform).buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            HStack(spacing: 14) {
                CheckRow(L("Screen Recording"), done: model.screenRecordingGranted).fixedSize()
                CheckRow(L("Accessibility"), done: model.accessibilityGranted).fixedSize()
            }
        }
    }

    // MARK: Pairing

    @ViewBuilder
    private var pairing: some View {
        HStack(spacing: 64) {
            VStack(alignment: .leading, spacing: 18) {
                LogoMark().frame(width: 56, height: 56)
                Eyebrow(model.connected ? L("Session active") : L("Sharing is on"))
                if model.connected { Headline((model.connectedDevice ?? L("A device")) + "\n", L("connected"), size: 42) } else { Headline(L("Scan with Remote Mac,\n"), L("connect"), size: 42) }
                Text(model.connected
                     ? L("This Mac is being used remotely right now. You can end the session here whenever you like; the same device can reconnect later without waiting for approval.")
                     : L("Open Remote Mac on your phone and scan the code, or share the link to your own device. Anyone who has the code can use this Mac."))
                    .font(Theme.font(14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Theme.blush, in: Capsule())
                }
                HStack(spacing: 10) {
                    if model.connected {
                        Button { model.disconnectClient() } label: { Label(L("Disconnect"), systemImage: "xmark") }
                            .buttonStyle(PillButtonStyle(primary: true))
                    } else if let url = model.pairingCode?.url {
                        ShareLink(item: url, subject: Text(L("Remote Mac link"))) { Label(L("Share"), systemImage: "square.and.arrow.up") }
                            .buttonStyle(PillButtonStyle(primary: true))
                    }
                    Button {
                        model.copyKey()
                        copied = true
                    } label: {
                        Label(copied ? L("Copied") : L("Copy key"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(PillButtonStyle(primary: false))
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 360, alignment: .leading)
            .riseIn()

            if let code = model.pairingCode {
                if model.connected {
                    SessionCard(device: model.connectedDevice ?? L("A device"), since: model.connectedSince ?? Date(), name: code.name, address: code.address, side: 280)
                        .riseIn(delay: 0.1)
                } else {
                    PairingCard(code: code.string, name: code.name, address: code.address, connected: false, qrSide: 280)
                        .riseIn(delay: 0.1)
                }
            } else {
                SoftCard { Text(L("Couldn't read the key")).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink) }
            }
        }
    }
}

/// Everything that is set once and then left alone: permissions, the login item, the key.
/// Asks about the oldest waiting device; the next one follows once it is answered.
struct ApprovalWindowView: View {
    @ObservedObject var model: HostModel

    var body: some View {
        ZStack {
            SoftBackground(motif: false)
            if let prompt = model.introductions.first {
                IntroductionPromptCard(email: prompt.email, deviceName: prompt.deviceName, own: prompt.own,
                                       allowOnce: { model.answer(prompt, allow: true, once: true) },
                                       allowAlways: { model.answer(prompt, allow: true) },
                                       deny: { model.answer(prompt, allow: false) })
                    .id(prompt.id)
            } else if let request = model.approvals.first {
                ApprovalPromptCard(deviceName: request.device.name, code: request.code,
                                   allow: { model.answer(request, allow: true) },
                                   deny: { model.answer(request, allow: false) })
                    .id(request.id)
            }
        }
        .frame(width: 400)
        .fixedSize()
    }
}

struct SettingsView: View {
    @ObservedObject var model: HostModel
    @State private var confirmingRenewal = false
    @State private var allDevicesShown = false
    @State private var allHistoryShown = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? L("development")
    }

    var body: some View {
        ZStack {
            SoftBackground(motif: false)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(L("Settings")).font(Theme.display(24, .bold)).tracking(-0.7).foregroundStyle(Theme.ink)
                    Spacer()
                    Button(L("Done")) { model.settingsShown = false }
                        .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                }

                // Long lists scroll inside the window; the title and the last row stay in view.
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        section(L("Account")) { AccountSection(model: model.account, offersApple: AppleSignInSupport.granted) }
                        section(L("General")) {
                            Toggle(isOn: $model.sharing) {
                                row(L("Share this Mac"), detail: L("When off, nobody can connect to this Mac, and the menu bar icon goes away."))
                            }
                            .toggleStyle(SoftToggleStyle())
                            Divider().opacity(0.4)
                            Toggle(isOn: Binding(get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) })) {
                                row(L("Start at login"), detail: L("Remote Mac is ready by itself when the Mac starts."))
                            }
                            .toggleStyle(SoftToggleStyle())
                            Divider().opacity(0.4)
                            LanguagePicker()
                        }

                        if model.sharing {
                            section(L("Permissions")) {
                                permission(L("Screen Recording"), detail: L("So I can send your screen to the device you connect from. Restart the app after changing it."),
                                           granted: model.screenRecordingGranted, pane: "Privacy_ScreenCapture")
                                Divider().opacity(0.4)
                                permission(L("Accessibility"), detail: L("So I can pass the keyboard and mouse on to this Mac."),
                                           granted: model.accessibilityGranted, pane: "Privacy_Accessibility")
                            }

                            section(L("Security")) {
                                HStack(spacing: 12) {
                                    row(L("Renew QR code"), detail: L("Makes a new key; the old code stops working, trusted devices are removed, and all of them scan again."))
                                    Spacer(minLength: 8)
                                    Button { confirmingRenewal = true } label: { Label(L("Renew"), systemImage: "arrow.triangle.2.circlepath") }
                                        .buttonStyle(PillButtonStyle(primary: false))
                                        .confirmationDialog("QR yenilensin mi?", isPresented: $confirmingRenewal) {
                                            Button(L("Renew"), role: .destructive) { model.regenerateKey() }
                                            Button(L("Cancel"), role: .cancel) {}
                                        } message: {
                                            Text(L("A new key is made. The old code and link stop working; the connected device is disconnected, trusted devices are removed, and every one of them has to scan the new code and be allowed again."))
                                        }
                                }
                            }

                            section(L("Trusted devices"), count: model.trustedDevices.count) {
                                if model.trustedDevices.isEmpty {
                                    row(L("No devices yet"), detail: L("A device asks for permission here the first time it connects; the ones you allow connect without asking afterwards."))
                                } else {
                                    let shown = model.trustedDevices.shown(expanded: allDevicesShown)
                                    DeviceList(rows: shown.map { device in
                                        DeviceRow(id: device.id, name: device.name,
                                                  detail: L("Allowed: ") + device.added.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.current.locale)))
                                    }) { row in
                                        if let device = model.trustedDevices.first(where: { $0.id == row.id }) { model.removeTrusted(device) }
                                    }
                                    if model.trustedDevices.count > 1 {
                                        Divider().opacity(0.4)
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.2)) { allDevicesShown.toggle() }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Text(allDevicesShown ? L("Show less") : L("Show all (\(model.trustedDevices.count))"))
                                                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                                                    .rotationEffect(.degrees(allDevicesShown ? 180 : 0))
                                            }
                                            .font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                                            .frame(maxWidth: .infinity).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            section(L("Connection history"), count: model.history.count) {
                                if model.history.isEmpty {
                                    row(L("No connections yet"), detail: L("Who connected to this Mac, when and for how long shows up here."))
                                } else {
                                    ForEach(Array(model.history.prefix(allHistoryShown ? model.history.count : 3))) { record in
                                        row(record.deviceName, detail: Self.historyDetail(record))
                                        Divider().opacity(0.4)
                                    }
                                    HStack {
                                        if model.history.count > 3 {
                                            Button(allHistoryShown ? L("Show less") : L("Show all (\(model.history.count))")) {
                                                withAnimation(.easeInOut(duration: 0.2)) { allHistoryShown.toggle() }
                                            }
                                        }
                                        Spacer()
                                        Button(L("Clear history")) { model.clearHistory() }
                                    }
                                    .buttonStyle(.plain).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 4)
                }
                .frame(maxHeight: max((NSScreen.main?.visibleFrame.height ?? 800) - 260, 320))

                HStack {
                    Text(L("Version \(version)")).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(L("Quit Remote Mac")) { NSApp.terminate(nil) }
                        .buttonStyle(.plain).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                }
            }
            .padding(28)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    private func section<Content: View>(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Eyebrow(title)
                if let count, count > 0 { CountBadge(count) }
            }
            SoftCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) { content() }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static func historyDetail(_ record: ConnectionRecord) -> String {
        let when = record.started.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.current.locale))
        if let duration = record.duration { return when + " · " + ConnectionRecord.lengthText(duration) }
        return when + (record.id == HostModel.shared.history.first?.id && HostModel.shared.connectedDevice != nil ? L(" · connected now") : L(" · duration unknown"))
    }

    private func row(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(Theme.font(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func permission(_ title: String, detail: String, granted: Bool, pane: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 20)).foregroundStyle(granted ? Theme.teal : Color(hex: 0xC8553D))
                .accessibilityLabel(granted ? L("Granted") : L("Not granted"))
            row(title, detail: detail)
            Spacer(minLength: 8)
            Button(granted ? L("System Settings") : L("Allow")) { model.openSettings(pane) }
                .buttonStyle(PillButtonStyle(primary: !granted))
        }
    }
}
