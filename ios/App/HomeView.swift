import RemoteClientCore
import RemoteKit
import RemoteUI
import SwiftUI

/// The first screen. A phone gets one column built around the Mac it already knows; a tablet has
/// room for the same things side by side, plus how it works and what the hands can do.
struct HomeView: View {
    @ObservedObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var settingsShown = false
    /// The key of the Mac swiped to.
    @State private var shown: Data?
    @State private var renaming: SavedHost?
    @State private var askingByEmail = false
    @State private var askEmail = ""
    @State private var newName = ""
    @State private var forgetting: SavedHost?

    var body: some View {
        GeometryReader { proxy in
            let wide = widthClass == .regular && proxy.size.width >= 700
            Group {
                if wide { tablet(landscape: proxy.size.width > proxy.size.height) } else { phone }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $settingsShown) { SettingsSheet(model: model) }
        .task {
            // Keeps the cards honest while this screen is up.
            var tick = 0
            while !Task.isCancelled {
                model.refreshPresence()
                // The account's device list changes rarely; every half minute is plenty.
                if tick % 3 == 0 { await model.account.refresh() }
                tick += 1
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .alert("E-postayla bağlan", isPresented: $askingByEmail) {
            TextField("ornek@eposta.com", text: $askEmail)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("İstek gönder") { model.ask(email: askEmail) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Bağlanmak istediğin kişinin Remote Mac hesabındaki e-posta adresini yaz. Onun Mac'inde onay istenir.")
        }
        .alert("Yeniden adlandır", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Ad", text: $newName)
            Button("Kaydet") { if let renaming { model.rename(renaming.code, to: newName) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Boş bırakırsan Mac'in kendi adı kullanılır.")
        }
        .confirmationDialog("\(forgetting?.title ?? "Bu Mac") unutulsun mu?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
            Button("Unut", role: .destructive) { if let forgetting { model.forget(forgetting.code) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Yeniden bağlanmak için Mac'teki kodu bir kez daha taraman gerekir.")
        }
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
            macCards(side: 150).riseIn(delay: 0.14)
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
                        macCards(side: 200).riseIn(delay: 0.14)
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
                        macCards(side: 170).frame(maxWidth: 340).riseIn(delay: 0.14)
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

    /// The Mac on screen: the one swiped to, or the most recent.
    private var shownHost: SavedHost? {
        model.hosts.all.first { $0.code.key.raw == shown } ?? model.hosts.all.first
    }

    /// One card per remembered Mac, swiped sideways; or what it takes to get the first.
    private func macCards(side: CGFloat) -> some View {
        let hosts = model.hosts.all
        return VStack(spacing: 12) {
            if hosts.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(hosts, id: \.code.key.raw) { host in
                            // Narrower than the screen, so the edge of the next card shows.
                            macCard(host, side: side).containerRelativeFrame(.horizontal) { width, _ in max(width - 30, 0) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $shown)
                HStack(spacing: 6) {
                    ForEach(hosts, id: \.code.key.raw) { host in
                        Capsule().fill(Theme.ink.opacity(host.code.key == shownHost?.code.key ? 1 : 0.2))
                            .frame(width: host.code.key == shownHost?.code.key ? 18 : 6, height: 6)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: shown)
                .accessibilityHidden(true)
            } else if let host = hosts.first {
                macCard(host, side: side)
            } else {
                emptyCard(side: side)
            }
        }
    }

    private struct Status {
        var label: String, detail: String
        /// Nil while the Mac is still being looked for.
        var online: Bool?
    }

    private func status(_ host: SavedHost) -> Status {
        switch model.presence[host.code.key.raw] {
        case .local: Status(label: "Çevrimiçi", detail: "Aynı ağda", online: true)
        case .remote: Status(label: "Çevrimiçi", detail: "İnternet üzerinden", online: true)
        case .offline: Status(label: "Çevrimdışı", detail: "Şu an ulaşılamıyor", online: false)
        case nil: Status(label: "Aranıyor…", detail: "Mac aranıyor", online: nil)
        }
    }

    private func lastSeen(_ date: Date?) -> String? {
        guard let date else { return nil }
        if Date().timeIntervalSince(date) < 60 { return "Son bağlantı az önce" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.unitsStyle = .full
        return "Son bağlantı " + formatter.localizedString(for: date, relativeTo: Date())
    }

    /// A saved Mac. A touch connects; holding it offers a new name or forgetting it.
    private func macCard(_ host: SavedHost, side: CGFloat) -> some View {
        let status = status(host)
        return Button { model.connect(toSaved: host.code) } label: {
            SoftCard(padding: 20) {
                VStack(spacing: 14) {
                    HStack(spacing: 8) {
                        LogoMark().frame(width: 22, height: 22)
                        Text("KAYITLI MAC").font(Theme.display(10, .semibold)).tracking(1.8)
                            .foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            Circle().fill(status.online == true ? Theme.teal : Theme.ink.opacity(0.3)).frame(width: 7, height: 7)
                            Text(status.label).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(status.online == true ? Theme.statusYellow : Theme.ink.opacity(0.07), in: Capsule())
                        .fixedSize()
                    }
                    TickGauge(progress: status.online == true ? 1 : status.online == false ? 0.08 : 0.45, thickness: side * 0.085) {
                        if let latency = host.lastLatencyMs {
                            VStack(spacing: 0) {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text("\(Int(latency.rounded()))").font(Theme.display(side * 0.19, .light)).tracking(-0.5)
                                    Text("ms").font(Theme.font(12, .semibold))
                                }
                                .foregroundStyle(Theme.ink)
                                Text("son seferde").font(Theme.font(10, .medium)).foregroundStyle(Theme.muted)
                            }
                        } else {
                            Image(systemName: "desktopcomputer").font(.system(size: side * 0.24)).foregroundStyle(Theme.ink)
                        }
                    }
                    .frame(width: side, height: side * 0.62)
                    .animation(.easeInOut(duration: 0.4), value: status.online)
                    VStack(spacing: 4) {
                        Text(host.title).font(Theme.display(18, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                            .lineLimit(1).truncationMode(.middle)
                        Text([status.detail, lastSeen(host.lastConnected)].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.font(13)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Bağlanmak için dokun")
        .contextMenu {
            Button { model.connect(toSaved: host.code) } label: { Label("Bağlan", systemImage: "arrow.right") }
            Button { newName = host.nickname ?? ""; renaming = host } label: { Label("Yeniden adlandır", systemImage: "pencil") }
            Button(role: .destructive) { forgetting = host } label: { Label("Unut", systemImage: "trash") }
        }
    }

    private func emptyCard(side: CGFloat) -> some View {
        SoftCard(padding: 20) {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    LogoMark().frame(width: 22, height: 22)
                    Text("MAC BEKLENİYOR").font(Theme.display(10, .semibold)).tracking(1.8)
                        .foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                    Spacer(minLength: 8)
                }
                TickGauge(progress: 0.25, thickness: side * 0.085) {
                    Image(systemName: "qrcode.viewfinder").font(.system(size: side * 0.24)).foregroundStyle(Theme.ink)
                }
                .frame(width: side, height: side * 0.62)
                VStack(spacing: 4) {
                    Text("Henüz bir Mac yok").font(Theme.display(18, .bold)).tracking(-0.3).foregroundStyle(Theme.ink)
                    Text("Mac'te Remote Mac'i aç, kodu tara").font(Theme.font(13)).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if let saved = shownHost {
                Button { model.connect(toSaved: saved.code) } label: { Label("Bağlan", systemImage: "arrow.right") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
                    .accessibilityLabel("\(saved.title) ile bağlan")
                Button { model.startScanning() } label: { Label("Başka bir Mac'in kodunu tara", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PillButtonStyle(primary: false, large: true))
            } else {
                Button { model.startScanning() } label: { Label("Kodu tara", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
            }
            EmailConnectButton(account: model.account) { askingByEmail = true }
            AccountMacs(account: model.account, saved: model.hosts.all.map(\.code)) { model.ask(device: $0) }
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
    @State private var forgetting: SavedHost?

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

                    section("Hesap") { AccountSection(model: model.account, offersApple: true) }

                    section("Kayıtlı Mac'ler") {
                        ForEach(model.hosts.all, id: \.code.key.raw) { host in
                            HStack(spacing: 12) {
                                StepBadge(symbol: "desktopcomputer").frame(width: 40, height: 40)
                                Text(host.title).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Button("Unut") { forgetting = host }
                                    .buttonStyle(.plain).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                                    .accessibilityLabel("\(host.title) unut")
                            }
                        }
                        if model.hosts.all.isEmpty {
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
        .confirmationDialog("\(forgetting?.title ?? "Bu Mac") unutulsun mu?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
            Button("Unut", role: .destructive) { if let forgetting { model.forget(forgetting.code) } }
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

/// "Connect by email", shown only while signed in.
private struct EmailConnectButton: View {
    @ObservedObject var account: AccountModel
    let action: () -> Void

    var body: some View {
        if account.signedIn {
            Button(action: action) { Label("E-postayla bağlan", systemImage: "envelope") }
                .buttonStyle(PillButtonStyle(primary: false, large: true))
        }
    }
}

/// The Macs on the account this device has not connected to yet; one tap asks the Mac to let it in.
private struct AccountMacs: View {
    @ObservedObject var account: AccountModel
    let saved: [PairingCode]
    let ask: (AccountDevice) -> Void

    var body: some View {
        let macs = account.profile?.hostsNotSaved(in: saved) ?? []
        if !macs.isEmpty {
            SoftCard(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow("Hesabındaki Mac'ler")
                    ForEach(macs) { mac in
                        HStack(spacing: 12) {
                            StepBadge(symbol: "desktopcomputer").frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mac.name).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text("İlk bağlantıda Mac'te bir kez onay istenir")
                                    .font(Theme.font(12)).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 8)
                            Button("Bağlan") { ask(mac) }
                                .buttonStyle(PillButtonStyle(primary: false))
                                .accessibilityLabel("\(mac.name) ile bağlan")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
