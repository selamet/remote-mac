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
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    LogoMark().frame(width: 34, height: 34)
                    Text("Remote Mac").font(Theme.display(17, .bold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Spacer()
                }

                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if model.ready, let code = model.pairingCode {
                    PairingCard(code: code.string, name: code.name, address: code.address, connected: model.connected, qrSide: 200)
                    Toggle(isOn: Binding(get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) })) {
                        Text("Girişte başlat").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    }
                    .toggleStyle(SoftToggleStyle())
                    .padding(.horizontal, 6)
                    HStack(spacing: 8) {
                        if model.connected {
                            Button("Bağlantıyı kes") { model.disconnectClient() }.buttonStyle(PillButtonStyle(primary: true))
                        } else {
                            Button("Remote Mac'i aç") { model.showKeyWindow() }.buttonStyle(PillButtonStyle(primary: true))
                            if let url = code.url {
                                ShareLink(item: url) { Text("Paylaş") }.buttonStyle(PillButtonStyle(primary: false))
                            }
                        }
                        Spacer()
                        Button("Çıkış") { NSApp.terminate(nil) }
                            .buttonStyle(.plain).font(Theme.font(13, .semibold)).foregroundStyle(Theme.muted)
                    }
                } else {
                    SoftCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Kurulum yarım kaldı").font(Theme.display(15, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                            Text("İki izin tamamlanınca bu Mac bağlanmaya hazır olacak.")
                                .font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            CheckRow("Ekran Kaydı", done: model.screenRecordingGranted)
                            CheckRow("Erişilebilirlik", done: model.accessibilityGranted)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Kuruluma devam et") { model.showKeyWindow() }.buttonStyle(PillButtonStyle(primary: true))
                        Spacer()
                        Button("Çıkış") { NSApp.terminate(nil) }.buttonStyle(PillButtonStyle(primary: false))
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

/// The app's one window: setup until both permissions are granted, the pairing code after.
struct MainView: View {
    @ObservedObject var model: HostModel
    @State private var logoReveal = 0.0
    @State private var contentShown = false
    @State private var started = false
    @State private var copied = false
    @State private var confirmingRenewal = false

    private var grantedCount: Int { (model.screenRecordingGranted ? 1 : 0) + (model.accessibilityGranted ? 1 : 0) }

    var body: some View {
        ZStack {
            SoftBackground()
            if !contentShown {
                LogoMark(reveal: logoReveal).frame(width: 160, height: 160)
            } else if model.ready {
                pairing.padding(.horizontal, 56).transition(.opacity)
            } else {
                setup.frame(width: 400).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: grantedCount)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: started)
        // Fills the window, title bar area included; the window itself sets the size.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) { PoweredBy().padding(.bottom, 18).padding(.trailing, 24) }
        .ignoresSafeArea()
        .onAppear(perform: play)
    }

    /// The logo draws itself, then makes room for what comes next.
    private func play() {
        logoReveal = 0
        contentShown = false
        withAnimation(.easeInOut(duration: 0.9)) { logoReveal = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { contentShown = true }
        }
    }

    // MARK: Setup, one permission at a time

    @ViewBuilder
    private var setup: some View {
        if !started && grantedCount == 0 {
            step(symbol: "hand.wave.fill", title: "Merhaba!",
                 body: "Bu Mac'i telefonundan ya da başka bir Mac'ten kullanabilmen için iki küçük izne ihtiyacım var. Söz, bir dakikanı almaz.",
                 note: nil, action: "Başlayalım") { started = true }
        } else if !model.screenRecordingGranted {
            if model.screenRecordingRequested {
                step(symbol: "arrow.clockwise", title: "Neredeyse oldu",
                     body: "Sistem Ayarları'nda “Remote Mac Sunucusu”nun yanındaki anahtarı aç. macOS bu izni ancak uygulama yeniden açılınca geçerli sayıyor; açtıysan beni yeniden başlat.",
                     note: "Ayarlar açılmadıysa: Gizlilik ve Güvenlik → Ekran ve Sistem Sesi Kaydı",
                     action: "Yeniden başlat") { model.relaunch() }
            } else {
                step(symbol: "display", title: "Önce ekranını görmem lazım",
                     body: "Ekranını yalnızca senin bağlandığın cihaza, uçtan uca şifreli olarak gönderirim. Başka hiçbir yere gitmez, hiçbir yerde saklanmaz.",
                     note: "1. adım: Ekran Kaydı izni", action: "İzin ver") { model.requestScreenRecording() }
            }
        } else {
            step(symbol: "keyboard.fill", title: "Şimdi de klavye ve fare",
                 body: "Telefonunda dokunduğunda ya da yazdığında bunu bu Mac'e iletebilmem için gerekli. Sen bağlı değilken hiçbir şeye dokunmam.",
                 note: "2. adım: Erişilebilirlik izni. Anahtarı açınca burası kendiliğinden ilerler.",
                 action: "İzin ver") { model.requestAccessibility() }
        }
    }

    private func step(symbol: String, title: String, body: String, note: String?, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            StepBadge(symbol: symbol).frame(width: 96, height: 96).riseIn()
            Eyebrow("Kurulum · \(grantedCount) / 2")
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
                CheckRow("Ekran Kaydı", done: model.screenRecordingGranted).fixedSize()
                CheckRow("Erişilebilirlik", done: model.accessibilityGranted).fixedSize()
            }
        }
    }

    // MARK: Pairing

    @ViewBuilder
    private var pairing: some View {
        HStack(spacing: 64) {
            VStack(alignment: .leading, spacing: 18) {
                LogoMark().frame(width: 56, height: 56)
                Eyebrow(model.connected ? "Oturum açık" : "Sunucu hazır")
                if model.connected { Headline("Bir cihaz\n", "bağlı", size: 42) } else { Headline("Remote Mac ile\n", "tara, bağlan", size: 42) }
                Text("Telefonunda Remote Mac'i açıp kodu tara ya da bağlantıyı kendi cihazına paylaş. Kodu alan herkes bu Mac'i kullanabilir.")
                    .font(Theme.font(14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Theme.blush, in: Capsule())
                }
                HStack(spacing: 10) {
                    if model.connected {
                        Button { model.disconnectClient() } label: { Label("Bağlantıyı kes", systemImage: "xmark") }
                            .buttonStyle(PillButtonStyle(primary: true))
                    } else if let url = model.pairingCode?.url {
                        ShareLink(item: url, subject: Text("Remote Mac bağlantısı")) { Label("Paylaş", systemImage: "square.and.arrow.up") }
                            .buttonStyle(PillButtonStyle(primary: true))
                    }
                    Button {
                        model.copyKey()
                        copied = true
                    } label: {
                        Label(copied ? "Kopyalandı" : "Anahtarı kopyala", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(PillButtonStyle(primary: false))
                }
                .padding(.top, 4)
                HStack(spacing: 18) {
                    Toggle(isOn: Binding(get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) })) {
                        Text("Girişte başlat").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    }
                    .toggleStyle(SoftToggleStyle())
                    .fixedSize()
                    Button { confirmingRenewal = true } label: { Label("QR'ı yenile", systemImage: "arrow.triangle.2.circlepath") }
                        .buttonStyle(.plain)
                        .font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                        .confirmationDialog("QR yenilensin mi?", isPresented: $confirmingRenewal) {
                            Button("Yenile", role: .destructive) {
                                copied = false
                                model.regenerateKey()
                            }
                            Button("Vazgeç", role: .cancel) {}
                        } message: {
                            Text("Yeni bir anahtar üretilir. Eski kod ve bağlantı çalışmaz olur; bağlı cihazın bağlantısı kesilir ve bütün cihazların yeni kodu taraması gerekir.")
                        }
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: 360, alignment: .leading)
            .riseIn()

            if let code = model.pairingCode {
                PairingCard(code: code.string, name: code.name, address: code.address, connected: model.connected, qrSide: 280)
                    .riseIn(delay: 0.1)
            } else {
                SoftCard { Text("Anahtar okunamadı").font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink) }
            }
        }
    }
}
