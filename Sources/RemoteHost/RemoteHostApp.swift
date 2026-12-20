import AppKit
import CoreImage
import RemoteUI
import SwiftUI

@main
struct RemoteHostApp: App {
    @NSApplicationDelegateAdaptor(HostAppDelegate.self) private var delegate
    @StateObject private var model = HostModel.shared

    var body: some Scene {
        MenuBarExtra {
            HostPanel(model: model)
        } label: {
            Image(nsImage: MenuBarIcon.image).accessibilityLabel("Remote Mac")
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon can be hidden (behind the notch, or by a crowded menu bar), so the key
/// window also appears at launch and whenever the app is opened again.
final class HostAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        HostModel.shared.showKeyWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        HostModel.shared.showKeyWindow()
        return false
    }
}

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
}

struct HostPanel: View {
    @ObservedObject var model: HostModel

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    LogoMark().frame(width: 34, height: 34)
                    Text("Remote Mac").font(Theme.font(20, .light)).foregroundStyle(Theme.ink)
                    Spacer()
                    StatusPill(model.connected ? "Bağlı" : "Bekliyor", active: model.connected)
                }

                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                SoftCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        permissionRow("Ekran Kaydı", granted: model.screenRecordingGranted,
                                      missing: "Ekran gönderilemez. İzin verdikten sonra uygulamayı yeniden açın.", pane: "Privacy_ScreenCapture")
                        permissionRow("Erişilebilirlik", granted: model.accessibilityGranted,
                                      missing: "Klavye ve fare bu Mac'e iletilemez.", pane: "Privacy_Accessibility")
                    }
                }

                Toggle(isOn: Binding(get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) })) {
                    Text("Girişte başlat").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                }
                .toggleStyle(.switch)
                .tint(Theme.ink)

                HStack(spacing: 8) {
                    Button("Anahtarı göster") {
                        model.showKeyWindow()
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    Button("Bağlantıyı kes") { model.disconnectClient() }
                        .buttonStyle(PillButtonStyle(primary: false))
                        .disabled(!model.connected)
                    Spacer()
                    Button("Çıkış") { NSApp.terminate(nil) }
                        .buttonStyle(PillButtonStyle(primary: false))
                }
            }
            .padding(20)
        }
        .frame(width: 400)
        .onAppear { model.refresh() }
    }

    @ViewBuilder
    private func permissionRow(_ title: String, granted: Bool, missing: String, pane: String) -> some View {
        HStack(alignment: .top) {
            CheckRow(title, detail: granted ? nil : missing, done: granted)
            if !granted {
                Button("Aç") { model.openSettings(pane) }.buttonStyle(PillButtonStyle(primary: false))
            }
        }
    }
}

struct KeyView: View {
    @ObservedObject var model: HostModel
    @State private var copied = false
    @State private var logoReveal = 0.0
    @State private var contentShown = false

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(spacing: 18) {
                LogoMark(reveal: logoReveal)
                    .frame(width: contentShown ? 64 : 150, height: contentShown ? 64 : 150)
                if contentShown {
                    content.transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(32)
        }
        .frame(width: 440, height: 640)
        .onAppear(perform: play)
    }

    /// The logo draws itself, then makes room for the QR code.
    private func play() {
        logoReveal = 0
        contentShown = false
        withAnimation(.easeInOut(duration: 0.9)) { logoReveal = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { contentShown = true }
        }
    }

    @ViewBuilder
    private var content: some View {
        Text("Telefonunla tara").font(Theme.font(30, .light)).foregroundStyle(Theme.ink)
        Text("iPhone'da Remote Mac'i açıp bu kodu tarayın. Başka bir Mac'ten bağlanacaksanız alttaki anahtarı girin.")
            .font(Theme.font(13)).foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        if let code = model.pairingCode {
            SoftCard(padding: 20) {
                VStack(spacing: 14) {
                    if let qr = QRCode.image(for: code.string) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 230, height: 230)
                            .accessibilityLabel("Bağlantı QR kodu")
                    }
                    Text(code.key.displayString)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                StatusPill(model.connected ? "Bağlı" : "Bekliyor", active: model.connected)
                Button(copied ? "Kopyalandı" : "Anahtarı kopyala") {
                    model.copyKey()
                    copied = true
                }
                .buttonStyle(PillButtonStyle(primary: true))
            }
            Text("Bu kodu gören herkes bu Mac'i kullanabilir.").font(Theme.font(11)).foregroundStyle(Theme.muted)
        } else {
            Text("Anahtar okunamadı").font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
        }
    }
}

enum QRCode {
    static func image(for text: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
