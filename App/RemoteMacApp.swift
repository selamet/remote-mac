import RemoteClientCore
import RemoteUI
import RemoteKit
import SwiftUI

@main
struct RemoteMacApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.light)
                .onOpenURL { model.open($0) }
                .onChange(of: scenePhase) { _, phase in
                    // Nothing may stay pressed on the Mac while the app is in the background.
                    if phase != .active { model.releaseHeldInput() } else { model.becameActive() }
                }
        }
    }
}

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            switch model.screen {
            case .welcome: WelcomeView(model: model)
            case .scanning: ScanView(model: model)
            case .connecting, .reconnecting: ConnectingView(model: model)
            case let .awaitingApproval(code):
                ZStack {
                    SoftBackground()
                    ApprovalWaitCard(code: code) { model.cancel() }.padding(24)
                }
            case .session: SessionView(model: model)
            case let .ended(reason): EndedView(model: model, reason: reason)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.screen)
    }
}

struct WelcomeView: View {
    @ObservedObject var model: AppModel
    @State private var logoReveal = 0.0
    @State private var contentShown = false

    var body: some View {
        ZStack {
            SoftBackground()
            if contentShown {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        LogoMark().frame(width: 40, height: 40)
                        Text("Remote Mac").font(Theme.display(16, .bold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    }
                    .riseIn()
                    Spacer(minLength: 16)
                    HeroCard(padding: 20) {
                        HStack(spacing: 16) {
                            LogoMark(ticks: Theme.lemon, pill: .white).frame(width: 76, height: 76)
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(["Uçtan uca şifreli", "Arada sunucu yok", "60 kare/sn"], id: \.self) { line in
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.lemon)
                                        Text(line).font(Theme.font(14, .semibold)).foregroundStyle(.white)
                                    }
                                }
                            }
                        }
                    }
                    .rotationEffect(.degrees(-4))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .riseIn(delay: 0.24)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 16)
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow("Uzaktan masaüstü")
                        Headline("Her yerden\n", "Mac'ine\nbağlan", size: 44)
                        Text("Mac'te Remote Mac'i aç, ekrandaki kodu tara. Gerisi kendiliğinden.")
                            .font(Theme.font(16)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .riseIn(delay: 0.08)
                    VStack(spacing: 12) {
                        Button { model.startScanning() } label: { Label("Kodu tara", systemImage: "qrcode.viewfinder") }
                            .buttonStyle(PillButtonStyle(primary: true, large: true))
                        if let saved = model.saved {
                            Button { model.connectToSaved() } label: { Label(saved.name, systemImage: "arrow.right") }
                                .buttonStyle(PillButtonStyle(primary: false, large: true))
                                .accessibilityLabel("\(saved.name) ile bağlan")
                        }
                    }
                    .padding(.top, 28)
                    .riseIn(delay: 0.16)
                    PoweredBy().frame(maxWidth: .infinity).padding(.top, 18)
                }
                .padding(.horizontal, 26).padding(.top, 18).padding(.bottom, 10)
                // On a tablet the content stays a readable column in the middle.
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 28) {
                    LogoMark(reveal: logoReveal).frame(width: 170, height: 170)
                    PoweredBy(size: 20, autoplay: true).opacity(logoReveal)
                }
            }
        }
        .onAppear(perform: play)
    }

    /// The logo draws itself, then makes room for the rest.
    private func play() {
        guard !contentShown else { return }
        withAnimation(.easeInOut(duration: 0.9)) { logoReveal = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) {
            withAnimation(.easeOut(duration: 0.25)) { contentShown = true }
        }
    }
}

struct ScanView: View {
    @ObservedObject var model: AppModel
    @State private var wrongCode = false
    @State private var breathing = false

    var body: some View {
        ZStack {
            ScannerView { text in
                if !model.scanned(text) { wrongCode = true }
            }
            .ignoresSafeArea()
            ViewfinderCorners()
                .stroke(wrongCode ? Theme.blush : Theme.lemon, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                .frame(width: 250, height: 250)
                .scaleEffect(breathing ? 1.04 : 1)
                .shadow(color: .black.opacity(0.35), radius: 8)
                .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { breathing = true } }
                .accessibilityHidden(true)
            VStack {
                HeroCard(padding: 14) {
                    HStack(spacing: 10) {
                        LogoMark(ticks: Theme.lemon, pill: .white).frame(width: 26, height: 26)
                        Text(wrongCode ? "Bu bir Remote Mac kodu değil" : "Mac'teki kodu çerçeveye al")
                            .font(Theme.font(15, .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 6)
                }
                .padding(.top, 20)
                Spacer()
                Button("Vazgeç") { model.cancel() }
                    .buttonStyle(PillButtonStyle(primary: false, large: true))
                    .padding(.horizontal, 26).padding(.bottom, 24)
                    // On a tablet the content stays a readable column in the middle.
                    .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
        }
    }
}

struct ConnectingView: View {
    @ObservedObject var model: AppModel
    @State private var turn = 0.0

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(spacing: 26) {
                Spacer()
                HeroCard(padding: 30) {
                    VStack(spacing: 20) {
                        TickGauge(progress: turn, thickness: 13, track: .white.opacity(0.14)) {
                            PulsingDot(color: Theme.lemon)
                        }
                        .frame(width: 170, height: 100)
                        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { turn = 1 } }
                        VStack(spacing: 6) {
                            Text(model.screen == .reconnecting ? "Yeniden bağlanıyor" : "Bağlanıyor").font(Theme.display(22, .bold)).tracking(-0.6).foregroundStyle(.white)
                            Text(model.hostName).font(Theme.mono(12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .frame(width: 230)
                }
                .riseIn()
                Spacer()
                Button("Vazgeç") { model.cancel() }.buttonStyle(PillButtonStyle(primary: false, large: true))
            }
            .padding(.horizontal, 26).padding(.bottom, 24)
            // On a tablet the content stays a readable column in the middle.
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
    }
}

struct SessionView: View {
    @ObservedObject var model: AppModel
    @State private var barShown = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // The picture keeps its size when the keyboard comes up; only the bars move.
            VideoSurface(view: model.video).ignoresSafeArea()
            VStack(spacing: 0) {
                if barShown {
                    HStack(spacing: 8) {
                        StatusPill((model.latencyMs.map { "\(Int($0.rounded())) ms" } ?? "Bağlı") + (model.relayed ? " · uzaktan" : ""), active: true)
                        // The extras show only where there is room for them; held upright there is not.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                Chip(String(model.framesPerSecond) + " kare/sn")
                                    .background(Color.white.opacity(0.85), in: Capsule())
                                if let status = model.hostStatus { HostStatusChip(status) }
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 8) {
                                if let status = model.hostStatus { HostStatusChip(status, compact: true) }
                                Spacer(minLength: 0)
                            }
                            Spacer(minLength: 0)
                        }
                        Button { withAnimation(.easeInOut(duration: 0.2)) { model.toggleApps() } } label: {
                            Image(systemName: "square.grid.2x2").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                .frame(width: 38, height: 38)
                                .background(model.appsShown ? Theme.lemon : Color.white.opacity(0.85), in: Circle())
                        }
                        .accessibilityLabel("Mac'teki uygulamalar")
                        optionsMenu
                        keysButton.background(Color.white.opacity(0.85), in: Circle())
                        Button { barShown = false } label: {
                            Image(systemName: "chevron.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                .frame(width: 38, height: 38)
                        }
                        .background(Color.white.opacity(0.85), in: Circle())
                        .accessibilityLabel("Çubuğu gizle")
                        Button { model.disconnect() } label: {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Theme.ink, in: Circle())
                        }
                        .accessibilityLabel("Bağlantıyı kes")
                    }
                    .padding(.horizontal, 12).padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    HStack(spacing: 8) {
                        Spacer()
                        keysButton.background(Color.white.opacity(0.85), in: Circle())
                        Button { withAnimation { barShown = true } } label: {
                            LogoMark(solid: true, ticks: .white, pill: .white).frame(width: 30, height: 30).padding(6)
                                .background(Color.black.opacity(0.45), in: Circle())
                        }
                        .accessibilityLabel("Çubuğu göster")
                    }
                    .padding(.horizontal, 12).padding(.top, 8)
                }
                if model.appsShown {
                    AppStrip(apps: model.apps) { model.open(app: $0) }
                        .padding(.horizontal, 12).padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                if model.keysShown {
                    if model.pictureSlides {
                        HStack {
                            Spacer()
                            PictureGrip { model.video.slide(dy: $0) }
                        }
                        .padding(.trailing, 12).padding(.bottom, 6)
                    }
                    KeyBar(model: model) { model.setKeys(shown: false) }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.keysShown)
        // In a window on iPad the system draws its bar regardless; hiding it only loses the inset.
        .statusBarHidden(UIDevice.current.userInterfaceIdiom != .pad)
        .persistentSystemOverlays(.hidden)
    }

    /// Everything that is set once and left alone lives in one menu, so the bar fits a phone held upright.
    private var optionsMenu: some View {
        Menu {
            Toggle(isOn: $model.soundOn) { Label("Mac'in sesi", systemImage: "speaker.wave.2") }
            Toggle(isOn: $model.curtainOn) { Label("Mac'in ekranını karart", systemImage: "eye.slash") }
            Toggle(isOn: $model.trackpadMode) { Label("İzleme dörtgeni kipi", systemImage: "cursorarrow.motionlines") }
            Toggle(isOn: $model.autoKeyboard) { Label("Oto klavye", systemImage: "keyboard.badge.ellipsis") }
            Picker("Görüntü kalitesi", selection: $model.quality) {
                ForEach(StreamQuality.allCases, id: \.self) { option in
                    Text("\(option.title) · \(option.detail)").tag(option)
                }
            }
            .pickerStyle(.inline)
            if model.displays.count > 1 {
                Picker("Gösterilen ekran", selection: Binding(get: { model.shownDisplay }, set: { model.show(display: $0) })) {
                    ForEach(model.displays, id: \.id) { display in Text(display.name).tag(display.id) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.85), in: Circle())
        }
        .accessibilityLabel("Oturum seçenekleri")
    }

    private var keysButton: some View {
        Button { model.setKeys(shown: !model.keysShown) } label: {
            Image(systemName: "keyboard").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 38, height: 38)
        }
        .accessibilityLabel(model.keysShown ? "Klavyeyi gizle" : "Klavye")
    }
}

struct EndedView: View {
    @ObservedObject var model: AppModel
    let reason: String

    var body: some View {
        ZStack {
            SoftBackground()
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                VStack(alignment: .leading, spacing: 14) {
                    LogoMark(ticks: Theme.ink.opacity(0.25)).frame(width: 72, height: 72)
                    Eyebrow("Oturum bitti")
                    Text(reason).font(Theme.display(34, .bold)).tracking(-1).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.hostName).font(Theme.mono(13)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
                .riseIn()
                VStack(spacing: 12) {
                    Button { model.reconnect() } label: { Label("Yeniden bağlan", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(primary: true, large: true))
                    Button("Vazgeç") { model.giveUp() }.buttonStyle(PillButtonStyle(primary: false, large: true))
                }
                .padding(.top, 28)
                .riseIn(delay: 0.1)
            }
            .padding(.horizontal, 26).padding(.bottom, 24)
            // On a tablet the content stays a readable column in the middle.
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
    }
}

/// Drag it up or down to move the picture while the keyboard covers part of it.
private struct PictureGrip: View {
    let slide: (CGFloat) -> Void
    @State private var last: CGFloat = 0

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.and.down").font(.system(size: 14, weight: .semibold))
            Text("Görüntüyü kaydır").font(Theme.font(13, .semibold))
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14).frame(height: 44)
        .background(Color.white.opacity(0.92), in: Capsule())
        .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    slide(value.translation.height - last)
                    last = value.translation.height
                }
                .onEnded { _ in last = 0 })
            .accessibilityLabel("Görüntüyü kaydır")
            .accessibilityHint("Yukarı ya da aşağı sürükle")
    }
}
