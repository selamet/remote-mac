import RemoteClientCore
import RemoteUI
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
                    if phase != .active { model.releaseHeldInput() }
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
            case .connecting: ConnectingView(model: model)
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
            VStack(spacing: 22) {
                Spacer()
                LogoMark(reveal: logoReveal)
                    .frame(width: contentShown ? 96 : 170, height: contentShown ? 96 : 170)
                if contentShown {
                    VStack(spacing: 22) {
                        Text("Her yerden\nMac'ine bağlan")
                            .font(Theme.font(38, .light)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                        Text("Mac'te Remote Mac Sunucusu'nu açın ve ekrandaki QR kodu tarayın.")
                            .font(Theme.font(15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("QR kodu tara") { model.startScanning() }
                            .buttonStyle(PillButtonStyle(primary: true))
                        if let saved = model.saved {
                            Button("\(saved.name) ile bağlan") { model.connectToSaved() }
                                .buttonStyle(PillButtonStyle(primary: false))
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                Spacer()
            }
            .padding(28)
        }
        .overlay(alignment: .bottom) { PoweredBy().padding(.bottom, 10) }
        .onAppear(perform: play)
    }

    /// The logo draws itself, then makes room for the rest.
    private func play() {
        guard !contentShown else { return }
        withAnimation(.easeInOut(duration: 0.9)) { logoReveal = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { contentShown = true }
        }
    }
}

struct ScanView: View {
    @ObservedObject var model: AppModel
    @State private var wrongCode = false

    var body: some View {
        ZStack {
            ScannerView { text in
                if !model.scanned(text) { wrongCode = true }
            }
            .ignoresSafeArea()
            VStack {
                Text(wrongCode ? "Bu bir Remote Mac kodu değil" : "Mac'teki QR kodu çerçeveye alın")
                    .font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(wrongCode ? Theme.blush : Theme.statusYellow, in: Capsule())
                    .padding(.top, 24)
                Spacer()
                Button("Vazgeç") { model.cancel() }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .padding(.bottom, 32)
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
            VStack(spacing: 20) {
                TickGauge(progress: turn, thickness: 12) { EmptyView() }
                    .frame(width: 150, height: 90)
                    .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { turn = 1 } }
                Text("Bağlanıyor…").font(Theme.font(28, .light)).foregroundStyle(Theme.ink)
                Text(model.hostName).font(Theme.font(14)).foregroundStyle(Theme.muted)
                Button("Vazgeç") { model.cancel() }.buttonStyle(PillButtonStyle(primary: false))
            }
            .padding(28)
        }
    }
}

struct SessionView: View {
    @ObservedObject var model: AppModel
    @State private var barShown = true

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VideoSurface(view: model.video).ignoresSafeArea()
            if barShown {
                HStack(spacing: 8) {
                    StatusPill(model.latencyMs.map { "\(Int($0.rounded())) ms" } ?? "Bağlı", active: true)
                    Chip(String(model.framesPerSecond) + " kare/sn")
                        .background(Color.white.opacity(0.85), in: Capsule())
                    Spacer()
                    Button("Gizle") { barShown = false }.buttonStyle(PillButtonStyle(primary: false))
                        .background(Color.white.opacity(0.85), in: Capsule())
                    Button("Bağlantıyı kes") { model.disconnect() }.buttonStyle(PillButtonStyle(primary: true))
                }
                .padding(.horizontal, 12).padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                HStack {
                    Spacer()
                    Button { withAnimation { barShown = true } } label: {
                        LogoMark(solid: true, ticks: .white, pill: .white).frame(width: 30, height: 30).padding(6)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Çubuğu göster")
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}

struct EndedView: View {
    @ObservedObject var model: AppModel
    let reason: String

    var body: some View {
        ZStack {
            SoftBackground()
            SoftCard {
                VStack(spacing: 16) {
                    LogoMark(ticks: Theme.ink.opacity(0.25)).frame(width: 64, height: 64)
                    Text(reason).font(Theme.font(28, .light)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    Text(model.hostName).font(Theme.font(13)).foregroundStyle(Theme.muted)
                    Button("Yeniden bağlan") { model.reconnect() }.buttonStyle(PillButtonStyle(primary: true))
                    Button("Vazgeç") { model.giveUp() }.buttonStyle(PillButtonStyle(primary: false))
                }
                .frame(maxWidth: 300)
            }
            .padding(24)
        }
    }
}
