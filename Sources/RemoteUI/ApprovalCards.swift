import SwiftUI
import RemoteKit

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
        .accessibilityLabel(L("Code ") + code.map(String.init).joined(separator: " "))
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
                    Eyebrow(L("Waiting for approval"))
                }
                Headline(L("Allow it "), L("on the Mac"), size: 28)
                ApprovalCode(code)
                Text(L("This device is connecting for the first time. When you see the same code on the Mac's screen, allow it; it won't be asked again on later connections."))
                    .font(Theme.font(14)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button(L("Cancel"), action: cancel).buttonStyle(PillButtonStyle(primary: false))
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
            Eyebrow(L("New device"))
            (Text(deviceName).font(Theme.display(24, .bold)) + Text(L("\nwants to connect")).font(Theme.display(24, .regular)))
                .tracking(-0.6).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ApprovalCode(code)
            Text(L("If the device's screen shows the same code, allow it. A device you allow connects without asking from then on; you can remove it in Settings."))
                .font(Theme.font(13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(L("Decline"), action: deny).buttonStyle(PillButtonStyle(primary: false, large: true))
                    .keyboardShortcut(.cancelAction)
                Button(action: allow) { Label(L("Allow"), systemImage: "checkmark") }
                    .buttonStyle(PillButtonStyle(primary: true, large: true))
            }
        }
        .padding(32)
        .frame(width: 400)
    }
}

/// Shown on the asking device while a Mac reached through the account decides.
public struct AskWaitCard: View {
    private let who: String
    private let cancel: () -> Void

    /// `who` is the address or the Mac that was asked.
    public init(who: String, cancel: @escaping () -> Void) {
        self.who = who
        self.cancel = cancel
    }

    public var body: some View {
        SoftCard {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    PulsingDot(color: Theme.teal)
                    Eyebrow(L("Waiting for an answer"))
                }
                Headline(L("Request "), L("sent"), size: 28)
                Text(who).font(Theme.mono(13)).foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.ink.opacity(0.07), in: Capsule())
                Text(L("An approval window opens on the other Mac's screen. The Mac must be on, with Remote Mac running and signed in. If no answer comes within two minutes, the request lapses."))
                    .font(Theme.font(14)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button(L("Cancel"), action: cancel).buttonStyle(PillButtonStyle(primary: false))
            }
            .frame(maxWidth: 320)
        }
    }
}

/// Shown on the Mac when someone asks through their account to connect.
public struct IntroductionPromptCard: View {
    private let email: String
    private let deviceName: String
    private let own: Bool
    private let allowOnce: () -> Void
    private let allowAlways: () -> Void
    private let deny: () -> Void

    /// `own` is true when the device is signed in to the same account as this Mac.
    public init(email: String, deviceName: String, own: Bool, allowOnce: @escaping () -> Void,
                allowAlways: @escaping () -> Void, deny: @escaping () -> Void) {
        self.email = email
        self.deviceName = deviceName
        self.own = own
        self.allowOnce = allowOnce
        self.allowAlways = allowAlways
        self.deny = deny
    }

    public var body: some View {
        VStack(spacing: 18) {
            StepBadge(symbol: own ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.questionmark")
                .frame(width: 84, height: 84)
            Eyebrow(own ? L("Your own account") : L("Another account"))
            (Text(email).font(Theme.display(20, .bold)) + Text(L("\nwants to connect")).font(Theme.display(20, .regular)))
                .tracking(-0.5).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .lineLimit(3).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text(deviceName).font(Theme.mono(13)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Theme.ink.opacity(0.07), in: Capsule())
                .accessibilityLabel(L("Device: \(deviceName)"))
            Text(own
                 ? L("This device is signed in with your account. If you allow it, it connects without asking from then on; you can remove it in Settings.")
                 : L("This person will see your screen and use your keyboard and mouse. Decline if you don't know them or weren't expecting it. Permission for this once ends when the session ends."))
                .font(Theme.font(13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if own {
                HStack(spacing: 10) {
                    Button(L("Decline"), action: deny).buttonStyle(PillButtonStyle(primary: false, large: true))
                        .keyboardShortcut(.cancelAction)
                    Button(action: allowAlways) { Label(L("Allow"), systemImage: "checkmark") }
                        .buttonStyle(PillButtonStyle(primary: true, large: true))
                }
            } else {
                VStack(spacing: 10) {
                    Button(action: allowOnce) { Label(L("Allow this once"), systemImage: "checkmark") }
                        .buttonStyle(PillButtonStyle(primary: true, large: true))
                    HStack(spacing: 10) {
                        Button(L("Decline"), action: deny).buttonStyle(PillButtonStyle(primary: false, large: true))
                            .keyboardShortcut(.cancelAction)
                        Button(L("Always allow"), action: allowAlways)
                            .buttonStyle(PillButtonStyle(primary: false, large: true))
                    }
                }
            }
        }
        .padding(32)
        .frame(width: 400)
    }
}
