import RemoteKit
import RemoteUI
import SwiftUI

/// The first screen. A phone gets one column built around the Mac it already knows; a tablet has
/// room for the same things side by side, plus how it works and what the hands can do.
struct HomeView: View {
    @ObservedObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var settingsShown = false

    var body: some View {
        GeometryReader { proxy in
            let wide = widthClass == .regular && proxy.size.width >= 700
            Group {
                if wide { tablet(landscape: proxy.size.width > proxy.size.height) } else { phone }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $settingsShown) { SettingsSheet(model: model) }
    }

    // MARK: Phone

    private var phone: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.riseIn()
            Spacer(minLength: 18)
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Uzaktan masaüstü")
                Headline("Mac'in\n", "cebinde", size: 44)
            }
            .riseIn(delay: 0.06)
            Spacer(minLength: 18)
            macCard.riseIn(delay: 0.14)
            Spacer(minLength: 18)
            actions.riseIn(delay: 0.22)
            PoweredBy().frame(maxWidth: .infinity).padding(.top, 16)
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)
    }

    // MARK: Tablet

    private func tablet(landscape: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header.riseIn()
            Spacer(minLength: 20)
            if landscape {
                HStack(alignment: .center, spacing: 48) {
                    pitch(headline: 60).frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 18) {
                        macCard.riseIn(delay: 0.14)
                        HStack(alignment: .top, spacing: 18) {
                            steps.riseIn(delay: 0.2)
                            gestures.riseIn(delay: 0.26)
                        }
                    }
                    .frame(maxWidth: 560)
                }
            } else {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .center, spacing: 32) {
                        pitch(headline: 52).frame(maxWidth: .infinity, alignment: .leading)
                        macCard.frame(maxWidth: 340).riseIn(delay: 0.14)
                    }
                    HStack(alignment: .top, spacing: 18) {
                        steps.riseIn(delay: 0.2)
                        gestures.riseIn(delay: 0.26)
                    }
                }
            }
            Spacer(minLength: 20)
            PoweredBy().frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 44).padding(.top, 24).padding(.bottom, 16)
        .frame(maxWidth: 1180).frame(maxWidth: .infinity)
    }

    private func pitch(headline: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Eyebrow("Uzaktan masaüstü")
            Headline("Mac'in\n", "her yerde\nyanında", size: headline)
            Text("Evde aynı ağdan, dışarıda internet üzerinden. Klavye ve fare bağlarsan iPad, Mac'inin ikinci ekranı gibi çalışır.")
                .font(Theme.font(17)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440, alignment: .leading)
            actions.frame(maxWidth: 380).padding(.top, 10)
        }
        .riseIn(delay: 0.06)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            LogoMark().frame(width: 40, height: 40)
            Text("Remote Mac").font(Theme.display(16, .bold)).tracking(-0.4).foregroundStyle(Theme.ink)
            Spacer()
            HeaderIconButton(symbol: "gearshape.fill", label: "Ayarlar") { settingsShown = true }
        }
    }

    /// The Mac this device already knows, ready to go; or what it takes to get one.
    private var macCard: some View {
        SoftCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: model.saved == nil ? "qrcode.viewfinder" : "desktopcomputer")
                        .font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.ink)
                        .frame(width: 52, height: 52).background(Color.white, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.saved?.name ?? "Henüz bir Mac yok").font(Theme.font(17, .semibold)).foregroundStyle(Theme.ink)
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            tag(model.saved == nil ? "Kod bekleniyor" : "Kayıtlı")
                            if model.saved != nil { tag("Şifreli") }
                        }
                    }
                    Spacer(minLength: 8)
                    if let saved = model.saved {
                        Button { model.connectToSaved() } label: {
                            Image(systemName: "arrow.up.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.35), in: Circle())
                                .overlay(Circle().strokeBorder(Theme.ink.opacity(0.16), lineWidth: 1))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(saved.name) ile bağlan")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    fact("Evde ", "doğrudan", " bağlanır")
                    fact("Dışarıda ", "internet üzerinden", "")
                    fact("Yeni cihaza ", "Mac'te onay", " gerekir")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(Theme.font(13, .medium)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Theme.ink.opacity(0.07), in: Capsule()).fixedSize()
    }

    /// One line of the card: a ringed mark, ticked once a Mac is saved.
    private func fact(_ before: String, _ strong: String, _ after: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                .foregroundStyle(model.saved == nil ? Color.clear : Theme.teal)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Theme.ink.opacity(0.16), lineWidth: 1))
                .accessibilityHidden(true)
            (Text(before) + Text(strong).fontWeight(.bold) + Text(after))
                .font(Theme.font(15)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if let saved = model.saved {
                Button { model.connectToSaved() } label: { Label("Bağlan", systemImage: "arrow.right") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
                    .accessibilityLabel("\(saved.name) ile bağlan")
                Button { model.startScanning() } label: { Label("Başka bir Mac'in kodunu tara", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PillButtonStyle(primary: false, large: true))
            } else {
                Button { model.startScanning() } label: { Label("Kodu tara", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
            }
        }
    }

    private var steps: some View {
        SoftCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Nasıl çalışır").font(Theme.display(15, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                step("macwindow", "Mac'te Remote Mac'i aç", "Menü çubuğundaki simgeden kodu göster.")
                step("qrcode.viewfinder", "Kodu tara", "Bir kez; sonra tek dokunuş yeter.")
                step("lock.shield", "Mac'te onayla", "Yeni cihazı ilk seferde sen içeri alırsın.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var gestures: some View {
        SoftCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Parmaklarınla").font(Theme.display(15, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                step("hand.draw", "İki parmak", "Sayfayı kaydırır.")
                step("rectangle.3.group", "Üç parmak", "Yana masaüstü değiştirir, yukarı Mission Control.")
                step("keyboard", "Klavye ve fare", "Bağlıysa kısayollarıyla birlikte Mac'e gider.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            StepBadge(symbol: symbol).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Everything that is chosen once and left alone, reachable without being in a session.
struct SettingsSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingForget = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "geliştirme"
    }

    var body: some View {
        ZStack {
            SoftBackground(motif: false)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("Ayarlar").font(Theme.display(26, .bold)).tracking(-0.7).foregroundStyle(Theme.ink)
                        Spacer()
                        Button("Bitti") { dismiss() }.buttonStyle(PillButtonStyle(primary: true))
                    }

                    section("Kayıtlı Mac") {
                        if let saved = model.saved {
                            HStack(spacing: 12) {
                                StepBadge(symbol: "desktopcomputer").frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(saved.name).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                    Text("Kod yeniden taranmadan bağlanılır").font(Theme.font(13)).foregroundStyle(Theme.muted)
                                }
                                Spacer(minLength: 8)
                                Button("Unut") { confirmingForget = true }
                                    .buttonStyle(.plain).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                            }
                        } else {
                            row("Kayıtlı Mac yok", "Bir kodu taradığında Mac burada görünür.")
                        }
                    }

                    section("Dokunma ve klavye") {
                        toggle("İzleme dörtgeni kipi", "Parmak imleci iter; kapalıyken dokunduğun yere tıklar.", $model.trackpadMode)
                        Divider().opacity(0.4)
                        toggle("Oto klavye", "Mac'te bir yazı alanına tıklayınca klavye kendiliğinden açılır.", $model.autoKeyboard)
                    }

                    section("Ses ve görüntü") {
                        toggle("Mac'in sesi", "Mac'te çalan ses bu cihazdan duyulur.", $model.soundOn)
                        Divider().opacity(0.4)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Görüntü kalitesi").font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink)
                            ForEach(StreamQuality.allCases, id: \.self) { option in
                                Button { model.quality = option } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: model.quality == option ? "largecircle.fill.circle" : "circle")
                                            .font(.system(size: 18)).foregroundStyle(model.quality == option ? Theme.teal : Theme.ink.opacity(0.3))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(option.title).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                                            Text(option.detail).font(Theme.font(12)).foregroundStyle(Theme.muted)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(model.quality == option ? .isSelected : [])
                            }
                        }
                    }

                    HStack {
                        Text("Sürüm \(version)").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                        Spacer()
                        PoweredBy()
                    }
                }
                .padding(24)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .confirmationDialog("Bu Mac unutulsun mu?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Unut", role: .destructive) { model.forgetSaved() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Yeniden bağlanmak için Mac'teki kodu bir kez daha taraman gerekir.")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            SoftCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) { content() }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { row(title, detail) }.toggleStyle(SoftToggleStyle())
    }
}
