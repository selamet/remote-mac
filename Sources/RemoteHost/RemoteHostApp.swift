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
                    Text("Remote Mac").font(Theme.font(20, .medium)).foregroundStyle(Theme.ink)
                    Spacer()
                    if model.ready { StatusPill(model.connected ? "Bağlı" : "Bekliyor", active: model.connected) }
                }

                if let problem = model.problem {
                    Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if model.ready, let code = model.pairingCode {
                    SoftCard(padding: 16) {
                        VStack(spacing: 10) {
                            StyledQRCode(code.string).frame(width: 210, height: 210)
                            Text(model.connected ? "Bir cihaz bağlı" : "Remote Mac ile tara")
                                .font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Toggle(isOn: Binding(get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) })) {
                        Text("Girişte başlat").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    }
                    .toggleStyle(SoftToggleStyle())
                    .padding(.horizontal, 6)
                    HStack(spacing: 8) {
                        if model.connected {
                            Button("Bağlantıyı kes") { model.disconnectClient() }.buttonStyle(PillButtonStyle(primary: true))
                        } else {
                            Button("Büyük göster") { model.showKeyWindow() }.buttonStyle(PillButtonStyle(primary: true))
                            if let url = code.url {
                                ShareLink(item: url) { Text("Paylaş") }.buttonStyle(PillButtonStyle(primary: false))
                            }
                        }
                        Spacer()
                        Button("Çıkış") { NSApp.terminate(nil) }.buttonStyle(PillButtonStyle(primary: false))
                    }
                } else {
                    SoftCard(padding: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Kurulum yarım kaldı").font(Theme.font(16, .semibold)).foregroundStyle(Theme.ink)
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
        .frame(width: 320)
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
            VStack(spacing: 18) {
                if model.ready || !contentShown {
                    LogoMark(reveal: logoReveal)
                        .frame(width: contentShown ? 56 : 150, height: contentShown ? 56 : 150)
                }
                if contentShown {
                    Group {
                        if model.ready { pairing } else { setup }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(32)
            .padding(.bottom, 14)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: grantedCount)
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: started)
        }
        .frame(width: 440, height: 720)
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 14) }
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
            StepBadge(symbol: symbol).frame(width: 84, height: 84)
            Text(title).font(Theme.font(30, .light)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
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
        Text(model.connected ? "Bağlısın" : "Remote Mac ile tara").font(Theme.font(28, .light)).foregroundStyle(Theme.ink)
        if let problem = model.problem {
            Text(problem).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.blush, in: Capsule())
        }
        if let code = model.pairingCode {
            SoftCard(padding: 18) {
                StyledQRCode(code.string).frame(width: 280, height: 280)
            }
            Text("Telefonunda Remote Mac'i açıp kodu tara ya da bağlantıyı kendi cihazına paylaş. Başka bir Mac'ten bağlanacaksan anahtarı kopyala.")
                .font(Theme.font(13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                StatusPill(model.connected ? "Bağlı" : "Bekliyor", active: model.connected)
                Button(copied ? "Kopyalandı" : "Anahtarı kopyala") {
                    model.copyKey()
                    copied = true
                }
                .buttonStyle(PillButtonStyle(primary: true))
                if let url = code.url {
                    ShareLink(item: url, subject: Text("Remote Mac bağlantısı")) { Text("Paylaş") }
                        .buttonStyle(PillButtonStyle(primary: false))
                }
            }
            Text("Bu kodu ya da bağlantıyı alan herkes bu Mac'i kullanabilir; yalnızca kendi cihazlarınla paylaş.")
                .font(Theme.font(11)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("QR'ı yenile") { confirmingRenewal = true }
                .buttonStyle(.plain)
                .font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink).underline()
                .confirmationDialog("QR yenilensin mi?", isPresented: $confirmingRenewal) {
                    Button("Yenile", role: .destructive) {
                        copied = false
                        model.regenerateKey()
                    }
                    Button("Vazgeç", role: .cancel) {}
                } message: {
                    Text("Yeni bir anahtar üretilir. Eski kod ve bağlantı çalışmaz olur; bağlı cihazın bağlantısı kesilir ve bütün cihazların yeni kodu taraması gerekir.")
                }
        } else {
            Text("Anahtar okunamadı").font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
        }
    }
}

