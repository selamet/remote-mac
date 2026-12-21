import AppKit
import RemoteClientCore
import RemoteKit
import RemoteUI
import SwiftUI

/// Which of the app's two sides the window shows.
@MainActor
final class AppNavigation: ObservableObject {
    enum Tab: String { case connect, share }
    static let shared = AppNavigation()
    /// Remembered, so the window opens on the side this Mac is used for.
    @Published var tab: Tab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }

    private init() {
        tab = UserDefaults.standard.string(forKey: "tab").flatMap(Tab.init) ?? .connect
    }
}

struct RootView: View {
    @ObservedObject var model: ClientModel
    @ObservedObject var host: HostModel
    @ObservedObject private var navigation = AppNavigation.shared
    /// Asked once, the first time the app opens on a Mac that has not been set up for either side.
    @AppStorage("welcomed") private var welcomed = false

    var body: some View {
        Group {
            if !welcomed && !host.sharing && model.keyText.isEmpty {
                WelcomeView(share: { welcomed = true; host.startSharing() },
                            connect: { welcomed = true; navigation.tab = .connect })
            } else {
                screens
            }
        }
        .sheet(isPresented: $host.settingsShown) { SettingsView(model: host) }
        .onAppear {
            // A Mac that is shared and has never connected anywhere opens on what it is for.
            if UserDefaults.standard.string(forKey: "tab") == nil, host.sharing, model.keyText.isEmpty {
                navigation.tab = .share
            }
            // `open -a "Remote Mac" --args -openSettings YES` lands on the settings.
            if UserDefaults.standard.bool(forKey: "openSettings") { host.settingsShown = true }
        }
    }

    /// The two sides of the app, switched at the top of the window.
    private func tabbed(busy: Bool) -> some View {
        ZStack {
            switch navigation.tab {
            case .connect: ConnectView(model: model, host: host, busy: busy)
            case .share:
                if host.sharing { MainView(model: host) } else { ShareOffView(host: host) }
            }
        }
        .overlay(alignment: .top) {
            HStack {
                Spacer()
                SideTabs(tab: $navigation.tab, sharing: host.sharing, connected: host.connected).disabled(busy)
                Spacer()
            }
            .overlay(alignment: .trailing) {
                HeaderIconButton(symbol: "gearshape.fill", label: "Ayarlar") { host.settingsShown = true }
            }
            .padding(.top, 14).padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var screens: some View {
        switch model.screen {
        case .connect:
            tabbed(busy: false)
        case .connecting:
            tabbed(busy: true)
        case let .awaitingApproval(code):
            ZStack {
                SoftBackground()
                ApprovalWaitCard(code: code) { model.disconnect() }
            }
        case let .asking(who):
            ZStack {
                SoftBackground()
                AskWaitCard(who: who) { model.cancelAsking() }
            }
        case .session:
            SessionView(model: model)
        case .reconnecting:
            ZStack {
                SoftBackground()
                SoftCard {
                    VStack(spacing: 16) {
                        HStack(spacing: 8) {
                            PulsingDot(color: Theme.teal)
                            Eyebrow("Bağlantı koptu")
                        }
                        Headline("Yeniden ", "bağlanıyor", size: 28)
                        Text(model.host).font(Theme.font(13)).foregroundStyle(Theme.muted)
                        Button("Vazgeç") { model.disconnect() }.buttonStyle(PillButtonStyle(primary: false))
                    }
                    .frame(width: 320)
                }
            }
        case let .ended(reason):
            EndedView(model: model, reason: reason)
        }
    }
}

/// What this Mac is for, asked once. Either answer leaves the other a click away.
struct WelcomeView: View {
    let share: () -> Void
    let connect: () -> Void

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(spacing: 26) {
                LogoMark().frame(width: 84, height: 84)
                Headline("Bu Mac'le ", "ne yapacaksın?", size: 36)
                HStack(alignment: .top, spacing: 20) {
                    choice(symbol: "display", title: "Bu Mac'i paylaş",
                           detail: "Evde açık kalan Mac. Diğer cihazların buraya bağlanır.", action: share)
                    choice(symbol: "laptopcomputer", title: "Başka bir Mac'e bağlan",
                           detail: "Yanındaki Mac. Evdeki Mac'in ekranını buradan kullanırsın.", action: connect)
                }
                Text("Diğerini sonradan istediğin zaman açabilirsin.").font(Theme.font(13)).foregroundStyle(Theme.muted)
            }
            .padding(40)
            .riseIn()
        }
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 12) }
    }

    private func choice(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SoftCard(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    StepBadge(symbol: symbol).frame(width: 64, height: 64)
                    Text(title).font(Theme.display(18, .bold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Text(detail).font(Theme.font(14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 250, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The switch between the app's two sides.
struct SideTabs: View {
    @Binding var tab: AppNavigation.Tab
    let sharing: Bool
    let connected: Bool

    var body: some View {
        HStack(spacing: 4) {
            item(.connect, "Bağlan", symbol: "arrow.up.right")
            item(.share, "Bu Mac'i paylaş", symbol: "display", dot: sharing)
        }
        .padding(4)
        .background(Color.white.opacity(0.85), in: Capsule())
        .shadow(color: Theme.ink.opacity(0.12), radius: 10, y: 4)
    }

    private func item(_ value: AppNavigation.Tab, _ title: String, symbol: String, dot: Bool = false) -> some View {
        let selected = tab == value
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { tab = value }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(title).font(Theme.font(13, .semibold))
                // Lit while this Mac can be reached; brighter while someone is on it.
                if dot { Circle().fill(connected ? Theme.lemon : Theme.teal).frame(width: 7, height: 7) }
            }
            .foregroundStyle(selected ? Color.white : Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(selected ? Theme.ink : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dot ? (connected ? "\(title), bir cihaz bağlı" : "\(title), açık") : title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The sharing tab while sharing is off.
struct ShareOffView: View {
    @ObservedObject var host: HostModel

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(spacing: 18) {
                StepBadge(symbol: "display").frame(width: 96, height: 96)
                Headline("Bu Mac'i ", "paylaş", size: 36)
                Text("Açınca bu Mac'e iPhone'undan, iPad'inden ya da başka bir Mac'ten bağlanabilirsin. İki izin ister, sonra bir kod gösterir. İstediğin an kapatırsın.")
                    .font(Theme.font(15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
                Button { host.startSharing() } label: { Label("Paylaşımı aç", systemImage: "arrow.right") }
                    .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(40)
            .riseIn()
        }
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 12) }
    }
}

struct ConnectView: View {
    @ObservedObject var model: ClientModel
    @ObservedObject var host: HostModel
    let busy: Bool

    var body: some View {
        ZStack {
            SoftBackground()
            HStack(spacing: 48) {
                VStack(alignment: .leading, spacing: 18) {
                    LogoMark().frame(width: 84, height: 84)
                    Eyebrow("Uzaktan masaüstü")
                    Headline("Her yerden\n", "Mac'ine bağlan", size: 42)
                    Text("Ekranı gör, klavye ve fareyle kullan. Ağır iş Mac'inde kalır.")
                        .font(Theme.font(15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) { Chip("Uçtan uca şifreli", selected: true); Chip("Sunucu yok"); Chip("60 kare/sn") }
                }
                .frame(maxWidth: 420, alignment: .leading)
                .riseIn()

                SoftCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Bağlan").font(Theme.display(22, .bold)).tracking(-0.6).foregroundStyle(Theme.ink)
                        field("Mac'in adı ya da adresi", text: $model.host, prompt: "mac-mini.local")
                        field("Anahtar", text: $model.keyText, prompt: "Diğer Mac'te “Anahtarı göster”")
                        if let error = model.formError {
                            Text(error).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Button { model.connect() } label: { Label(busy ? "Bağlanıyor…" : "Bağlan", systemImage: "arrow.right") }
                                .buttonStyle(PillButtonStyle(primary: true))
                                .disabled(busy || !model.canConnect)
                                .keyboardShortcut(.defaultAction)
                            if busy {
                                Button("Vazgeç") { model.disconnect() }.buttonStyle(PillButtonStyle(primary: false))
                            }
                        }
                        Divider().opacity(0.4)
                        Button { host.settingsShown = true } label: {
                            AccountLabel(account: model.account)
                        }
                        .buttonStyle(PillButtonStyle(primary: false))
                        .disabled(busy)
                        EmailConnect(account: model.account, busy: busy) { model.ask(email: $0) }
                        AccountMacs(account: model.account, savedKey: model.keyText, busy: busy) { model.ask(device: $0) }
                    }
                    .frame(width: 320)
                }
                .riseIn(delay: 0.1)
            }
            .padding(40)
        }
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 12) }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted)
            TextField(prompt, text: text)
                .textFieldStyle(.plain)
                .font(Theme.font(14))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.white.opacity(0.75), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.15), lineWidth: 1))
                .disabled(busy)
        }
    }
}

/// The Macs on the account other than the one whose key is in the form; one click asks the Mac to let this one in.
struct AccountMacs: View {
    @ObservedObject var account: AccountModel
    let savedKey: String
    let busy: Bool
    let ask: (AccountDevice) -> Void

    var body: some View {
        let saved = (try? SharedKey(displayString: savedKey)).map { [PairingCode(name: "", address: nil, key: $0)] } ?? []
        let macs = account.profile?.hostsNotSaved(in: saved) ?? []
        if !macs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Hesabındaki Mac'ler").font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted)
                ForEach(macs) { mac in
                    HStack(spacing: 8) {
                        Image(systemName: "desktopcomputer").foregroundStyle(Theme.ink).accessibilityHidden(true)
                        Text(mac.name).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Bağlan") { ask(mac) }
                            .buttonStyle(PillButtonStyle(primary: false))
                            .accessibilityLabel("\(mac.name) ile bağlan")
                    }
                }
            }
            .disabled(busy)
            .task { await account.refresh() }
        }
    }
}

/// Asking someone by their address, offered only while signed in.
struct EmailConnect: View {
    @ObservedObject var account: AccountModel
    let busy: Bool
    let ask: (String) -> Void
    @State private var email = ""

    var body: some View {
        if account.signedIn {
            VStack(alignment: .leading, spacing: 6) {
                Text("Başka birinin Mac'i").font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    TextField("onun@eposta.com", text: $email)
                        .textFieldStyle(.plain)
                        .font(Theme.font(14))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.white.opacity(0.75), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.15), lineWidth: 1))
                        .textContentType(.emailAddress)
                        .accessibilityLabel("Bağlanmak istediğin kişinin e-posta adresi")
                        .onSubmit { ask(email) }
                    Button("İste") { ask(email) }
                        .buttonStyle(PillButtonStyle(primary: false))
                        .disabled(email.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .disabled(busy)
        }
    }
}

/// The signed-in address, or an invitation to sign in.
struct AccountLabel: View {
    @ObservedObject var account: AccountModel

    var body: some View {
        Label(account.email ?? "Hesapla giriş yap", systemImage: "person.crop.circle")
    }
}

struct SessionView: View {
    @ObservedObject var model: ClientModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LogoMark().frame(width: 26, height: 26)
                Text(model.host).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                StatusPill("Bağlı", active: true)
                Spacer()
                TickGauge(progress: GaugeMath.progress(value: model.latencyMs ?? 0, target: 60), thickness: 6) {
                    Text(model.latencyMs.map { "\(Int($0.rounded())) ms" } ?? "– ms")
                        .font(Theme.font(11, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                }
                .frame(width: 92, height: 34)
                .help("Gecikme: yakalamadan bu Mac'e ulaşana kadar. 60 ms'de gösterge dolar.")
                Chip(String(model.framesPerSecond) + " kare/sn")
                if let status = model.hostStatus { HostStatusChip(status) }
                HeaderIconButton(symbol: model.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                 label: model.soundOn ? "Sesi kapat" : "Sesi aç") { model.soundOn.toggle() }
                if model.displays.count > 1 {
                    Menu {
                        ForEach(model.displays, id: \.id) { display in
                            Button { model.show(display: display.id) } label: {
                                if display.id == model.shownDisplay { Label(display.name, systemImage: "checkmark") } else { Text(display.name) }
                            }
                        }
                    } label: { Image(systemName: "display.2") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Gösterilen ekran")
                    .accessibilityLabel("Gösterilen ekran")
                }
                HeaderIconButton(symbol: model.curtainOn ? "eye.slash.fill" : "eye",
                                 label: model.curtainOn ? "Gizlilik perdesini kaldır" : "Mac'in ekranını karart") { model.curtainOn.toggle() }
                QualityMenu(quality: $model.quality) { Text(model.quality.title) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Görüntü kalitesi: " + model.quality.detail)
                Button("Tam ekran") { model.toggleFullScreen() }.buttonStyle(PillButtonStyle(primary: false))
                Button("Bağlantıyı kes") { model.disconnect() }.buttonStyle(PillButtonStyle(primary: true))
            }
            // Room for the window buttons, which float over this bar now that the title bar is hidden.
            .padding(.leading, 84).padding(.trailing, 16).padding(.vertical, 8)
            .background(SoftBackground(motif: false))

            VideoSurface(view: model.view).background(Color.black)

            HStack {
                if let size = model.pictureSize {
                    Text(verbatim: "\(size.width) × \(size.height)").font(Theme.font(12, .medium)).foregroundStyle(Theme.muted).monospacedDigit()
                }
                Spacer()
                Text(model.capturesSystemShortcuts
                     ? "Bu pencere öndeyken bütün kısayollar diğer Mac'e gider"
                     : "⌘Tab ve ⌘Boşluk bu Mac'te kalır. Göndermek için Erişilebilirlik izni verin.")
                    .font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Theme.cream)
        }
    }
}

struct VideoSurface: NSViewRepresentable {
    let view: VideoDisplayView
    func makeNSView(context: Context) -> VideoDisplayView { view }
    func updateNSView(_ nsView: VideoDisplayView, context: Context) {}
}

struct EndedView: View {
    @ObservedObject var model: ClientModel
    let reason: String

    var body: some View {
        ZStack {
            SoftBackground()
            SoftCard {
                VStack(spacing: 16) {
                    LogoMark(ticks: Theme.ink.opacity(0.25)).frame(width: 64, height: 64)
                    Text(reason).font(Theme.display(24, .bold)).tracking(-0.7).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    Text(model.host).font(Theme.font(13)).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        Button("Yeniden bağlan") { model.connect() }
                            .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                        Button("Vazgeç") { model.giveUp() }.buttonStyle(PillButtonStyle(primary: false))
                    }
                }
                .frame(width: 340)
            }
        }
    }
}
