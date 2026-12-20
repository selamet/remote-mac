import SwiftUI

/// The four digits both screens show while a new device waits to be let in.
public struct ApprovalCode: View {
    private let code: String
    private let size: CGFloat

    public init(_ code: String, size: CGFloat = 40) {
        self.code = code
        self.size = size
    }

    public var body: some View {
        HStack(spacing: size * 0.22) {
            ForEach(Array(code.enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(Theme.mono(size, .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: size * 1.05, height: size * 1.45)
                    .background(Theme.lemon, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kod " + code.map(String.init).joined(separator: " "))
    }
}

/// Shown on the device that is asking: wait for the person at the Mac.
public struct ApprovalWaitCard: View {
    private let code: String
    private let cancel: () -> Void

    public init(code: String, cancel: @escaping () -> Void) {
        self.code = code
        self.cancel = cancel
    }

    public var body: some View {
        SoftCard {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    PulsingDot(color: Theme.teal)
                    Eyebrow("Onay bekleniyor")
                }
                Headline("Mac'te ", "izin ver", size: 28)
                ApprovalCode(code)
                Text("Bu cihaz ilk kez bağlanıyor. Mac'in ekranında aynı kodu görünce izin ver; sonraki bağlantılarda sorulmaz.")
                    .font(Theme.font(14)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Vazgeç", action: cancel).buttonStyle(PillButtonStyle(primary: false))
            }
            .frame(maxWidth: 320)
        }
    }
}

/// Shown on the Mac: a new device wants in.
public struct ApprovalPromptCard: View {
    private let deviceName: String
    private let code: String
    private let allow: () -> Void
    private let deny: () -> Void

    public init(deviceName: String, code: String, allow: @escaping () -> Void, deny: @escaping () -> Void) {
        self.deviceName = deviceName
        self.code = code
        self.allow = allow
        self.deny = deny
    }

    public var body: some View {
        VStack(spacing: 18) {
            StepBadge(symbol: "lock.shield").frame(width: 84, height: 84)
            Eyebrow("Yeni cihaz")
            (Text(deviceName).font(Theme.display(24, .bold)) + Text("\nbağlanmak istiyor").font(Theme.display(24, .regular)))
                .tracking(-0.6).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ApprovalCode(code)
            Text("Cihazın ekranında aynı kod varsa izin ver. İzin verdiğin cihaz bundan sonra sormadan bağlanır; Ayarlar'dan kaldırabilirsin.")
                .font(Theme.font(13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Reddet", action: deny).buttonStyle(PillButtonStyle(primary: false, large: true))
                    .keyboardShortcut(.cancelAction)
                Button(action: allow) { Label("İzin ver", systemImage: "checkmark") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
            }
        }
        .padding(32)
        .frame(width: 400)
    }
}
