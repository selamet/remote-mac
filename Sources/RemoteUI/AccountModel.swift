import Foundation
import RemoteKit
import SwiftUI

/// Signing in to the optional account, shared by the Mac and iOS apps.
@MainActor
public final class AccountModel: ObservableObject {
    public enum Stage: Equatable {
        case signedOut
        /// A code was mailed to this address and is waited for.
        case awaitingCode(email: String)
        case signedIn
    }

    /// How this device introduces itself to the account.
    public struct Device: Sendable {
        public var name: String
        public var kind: DeviceKind
        /// The public half of the device's signing key.
        public var key: Data

        public init(name: String, kind: DeviceKind, key: Data) {
            self.name = name
            self.kind = kind
            self.key = key
        }
    }

    /// Where the credential is kept between launches; the keychain outside tests.
    public struct Storage {
        public var load: () -> AccountCredential?
        public var save: (AccountCredential) -> Void
        public var delete: () -> Void

        public init(load: @escaping () -> AccountCredential?, save: @escaping (AccountCredential) -> Void, delete: @escaping () -> Void) {
            self.load = load
            self.save = save
            self.delete = delete
        }

        public static func keychain(service: String) -> Storage {
            Storage(
                load: { AccountStore.load(service: service) },
                save: { try? AccountStore.save($0, service: service) },
                delete: { AccountStore.delete(service: service) })
        }
    }

    @Published public private(set) var stage: Stage = .signedOut
    @Published public private(set) var profile: AccountProfile?
    @Published public private(set) var busy = false
    /// What went wrong, in words for the person; nil when nothing did.
    @Published public private(set) var message: String?

    private let client: AccountClient
    /// What the next sign-in says this device is. A Mac changes kind as sharing is turned on and off.
    public var device: Device
    private let storage: Storage
    private var credential: AccountCredential?

    public init(client: AccountClient = AccountClient(), device: Device, storage: Storage) {
        self.client = client
        self.device = device
        self.storage = storage
        credential = storage.load()
        if credential != nil { stage = .signedIn }
    }

    public var email: String? { credential?.email }
    public var token: String? { credential?.token }
    public var signedIn: Bool { credential != nil }

    public func requestCode(email: String) async {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // The service decides what an address is; this only spares a round trip for the obvious.
        guard email.contains("@"), !email.contains(" ") else {
            message = Self.words(for: .badEmail)
            return
        }
        await attempt {
            try await self.client.start(email: email, language: L10n.current.language)
            self.stage = .awaitingCode(email: email)
        }
    }

    public func submit(code: String) async {
        guard case .awaitingCode(let email) = stage else { return }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        await attempt {
            let credential = try await self.client.verify(
                email: email, code: code, deviceName: self.device.name, kind: self.device.kind, key: self.device.key)
            self.storage.save(credential)
            self.credential = credential
            self.stage = .signedIn
        }
        if signedIn { await refresh() }
    }

    /// The nonce an Apple sign-in request must carry for this device.
    public var appleNonce: String { AccountClient.appleNonce(for: device.key) }

    /// Signs in with what Sign in with Apple returned, from either signed-out step.
    public func signInWithApple(identityToken: String) async {
        guard !signedIn else { return }
        await attempt {
            let credential = try await self.client.appleSignIn(
                identityToken: identityToken, deviceName: self.device.name, kind: self.device.kind, key: self.device.key)
            self.storage.save(credential)
            self.credential = credential
            self.stage = .signedIn
        }
        if signedIn { await refresh() }
    }

    /// Says why Apple's own sheet did not end in a sign-in.
    public func appleFailed() {
        message = L("Apple ile giriş tamamlanamadı. Yeniden dene ya da e-postayla giriş yap.")
    }

    /// Back from the code step to typing an address.
    public func startOver() {
        guard case .awaitingCode = stage else { return }
        stage = .signedOut
        message = nil
    }

    /// Fetches the device list. Without a network the device stays signed in with what it knew.
    public func refresh() async {
        guard let token else { return }
        do {
            profile = try await client.profile(token: token)
        } catch AccountError.signedOut {
            forget()
            message = L("Bu cihaz hesaptan çıkarılmış. Yeniden giriş yapabilirsin.")
        } catch {}
    }

    /// Takes this device off the account. It is forgotten here even if the service cannot be told.
    public func signOut() async {
        guard let token else { return }
        busy = true
        try? await client.signOut(token: token)
        busy = false
        forget()
    }

    public func deleteAccount() async {
        guard let token else { return }
        await attempt {
            try await self.client.deleteAccount(token: token)
            self.forget()
        }
    }

    public func remove(deviceID: String) async {
        guard let token else { return }
        await attempt { try await self.client.removeDevice(token: token, id: deviceID) }
        await refresh()
    }

    public func clearMessage() { message = nil }

    private func forget() {
        storage.delete()
        credential = nil
        profile = nil
        stage = .signedOut
        message = nil
    }

    private func attempt(_ work: @escaping () async throws -> Void) async {
        busy = true
        message = nil
        do {
            try await work()
        } catch AccountError.signedOut {
            forget()
            message = L("Bu cihaz hesaptan çıkarılmış. Yeniden giriş yapabilirsin.")
        } catch let error as AccountError {
            message = Self.words(for: error)
        } catch {
            message = Self.words(for: .server)
        }
        busy = false
    }

    static func words(for error: AccountError) -> String {
        switch error {
        case .badEmail: return L("Bu bir e-posta adresi gibi görünmüyor.")
        case .wrongCode: return L("Kod yanlış ya da süresi dolmuş.")
        case .tooSoon(let seconds): return L("Az önce kod gönderdik. \(seconds) saniye sonra yeniden isteyebilirsin.")
        case .tooMany: return L("Çok fazla kod istendi. Bir süre sonra yeniden dene.")
        case .tooManyDevices: return L("Hesapta en fazla 20 cihaz olabilir. Önce birini çıkar.")
        case .appleRefused: return L("Apple ile giriş doğrulanamadı. Yeniden dene ya da e-postayla giriş yap.")
        case .mailFailed: return L("Kod e-postası gönderilemedi. Biraz sonra yeniden dene.")
        case .unreachable: return L("Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.")
        case .signedOut, .notFound, .answered, .server: return L("Bir şeyler ters gitti. Biraz sonra yeniden dene.")
        }
    }
}
