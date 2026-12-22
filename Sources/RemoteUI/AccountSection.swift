import AuthenticationServices
import RemoteKit
import SwiftUI

/// The account part of a settings screen: sign in with an emailed code, then the devices on the account.
/// Meant to sit inside a card; the apps give it their own heading.
public struct AccountSection: View {
    @ObservedObject private var model: AccountModel
    @State private var email = ""
    @State private var code = ""
    @State private var confirmingDelete = false
    @State private var removing: AccountDevice?

    private let offersApple: Bool

    /// `offersApple` shows Sign in with Apple; only an app signed with that capability may ask for it.
    public init(model: AccountModel, offersApple: Bool = false) {
        self.model = model
        self.offersApple = offersApple
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.stage {
            case .signedOut: signedOut
            case .awaitingCode(let email): awaitingCode(email)
            case .signedIn: signedIn
            }
            if let message = model.message {
                Text(message).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await model.refresh() }
        .confirmationDialog(L("Delete account"), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(L("Delete the account and all its data"), role: .destructive) { Task { await model.deleteAccount() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Your email address and device list are deleted from the server. Macs you paired with a code stay on this device."))
        }
        .confirmationDialog(
            L("Remove device from account"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { device in
            Button(L("Remove \(device.name) from your account"), role: .destructive) { Task { await model.remove(deviceID: device.id) } }
            Button(L("Cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("That device will be signed out of the account."))
        }
    }

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: 12) {
            note(L("The account is optional. If you sign in, your Macs show up on every device you sign in on, and you can connect to someone else by their email."))
            field(L("Your email address"), text: $email)
                #if os(iOS)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                #endif
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                .onSubmit { requestCode() }
            Button(model.busy ? L("Sending…") : L("Send code")) { requestCode() }
                .buttonStyle(PillButtonStyle(primary: true))
                .disabled(model.busy || email.trimmingCharacters(in: .whitespaces).isEmpty)
            if offersApple { appleButton }
        }
    }

    private var appleButton: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.ink.opacity(0.12)).frame(height: 1)
                Text(L("or")).font(Theme.font(12, .semibold)).foregroundStyle(Theme.muted)
                Rectangle().fill(Theme.ink.opacity(0.12)).frame(height: 1)
            }
            .accessibilityHidden(true)
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email]
                // Ties what Apple returns to this device; the service checks it.
                request.nonce = model.appleNonce
            } onCompletion: { result in
                switch result {
                case .success(let authorization):
                    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                          let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                        model.appleFailed()
                        return
                    }
                    Task { await model.signInWithApple(identityToken: token) }
                case .failure(let error):
                    // Closing the sheet is a choice, not a failure.
                    if (error as? ASAuthorizationError)?.code != .canceled { model.appleFailed() }
                }
            }
            // Apple's own button, untouched: its logo, wording and proportions are theirs and are
            // what review checks. It is only sized (never under 140 by 30) and given the round ends
            // the other buttons have, and it is no smaller than the emailed-code button above it.
            .signInWithAppleButtonStyle(.black)
            .frame(maxWidth: 340).frame(height: 44)
            .clipShape(Capsule())
            .frame(maxWidth: .infinity, alignment: .center)
            .disabled(model.busy)
        }
    }

    private func awaitingCode(_ address: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            note(L("We sent a 6-digit code to \(address). The code is valid for 10 minutes."))
            field(L("6-digit code"), text: $code)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .textContentType(.oneTimeCode)
                .onSubmit { submit() }
            HStack(spacing: 10) {
                Button(model.busy ? L("Signing in…") : L("Sign in")) { submit() }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(model.busy || code.trimmingCharacters(in: .whitespaces).count < 6)
                Button(L("Change address")) {
                    code = ""
                    model.startOver()
                }
                .buttonStyle(PillButtonStyle(primary: false))
                .disabled(model.busy)
            }
        }
    }

    private var signedIn: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.email ?? "").font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(L("Signed in")).font(Theme.font(13)).foregroundStyle(Theme.muted)
            }
            if let devices = model.profile?.devices, !devices.isEmpty {
                Divider().opacity(0.4)
                ForEach(devices) { device in
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbol(device.kind)).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.ink).frame(width: 26)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(device.current ? L("This device") : Self.label(device.kind))
                                .font(Theme.font(12)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        if !device.current {
                            Button(L("Remove from account")) { removing = device }
                                .buttonStyle(.plain).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                                .accessibilityLabel(L("Remove \(device.name) from the account"))
                        }
                    }
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 10) {
                Button(L("Sign out")) { Task { await model.signOut() } }
                    .buttonStyle(PillButtonStyle(primary: false))
                Button(L("Delete account")) { confirmingDelete = true }
                    .buttonStyle(PillButtonStyle(primary: false))
            }
            .disabled(model.busy)
        }
    }

    private func requestCode() {
        code = ""
        Task { await model.requestCode(email: email) }
    }

    private func submit() {
        Task { await model.submit(code: code) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .font(Theme.font(15))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Color.white.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.15), lineWidth: 1))
            .accessibilityLabel(prompt)
    }

    static func symbol(_ kind: DeviceKind) -> String {
        switch kind {
        case .macHost: return "desktopcomputer"
        case .mac: return "laptopcomputer"
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        }
    }

    static func label(_ kind: DeviceKind) -> String {
        switch kind {
        case .macHost: return L("Mac that can be connected to")
        case .mac: return "Mac"
        case .iphone: return L("iPhone")
        case .ipad: return L("iPad")
        }
    }
}
