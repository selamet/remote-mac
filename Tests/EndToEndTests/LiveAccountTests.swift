import Foundation
import RemoteClientCore
import RemoteHostCore
import RemoteKit
import Testing

/// Runs the Swift side against the real account service. Skipped unless a service is named:
///
///     cd accounts && ACCOUNTS_DB=/tmp/a.db PORT=47899 python3 -u accounts_server.py > /tmp/a.log &
///     ACCOUNTS_TEST_URL=http://127.0.0.1:47899 ACCOUNTS_TEST_LOG=/tmp/a.log swift test --filter LiveAccountTests
///
/// The service must be started without a mail key, so that it writes the codes to its log.
private let liveURL = ProcessInfo.processInfo.environment["ACCOUNTS_TEST_URL"].flatMap(URL.init(string:))
private let liveLog = ProcessInfo.processInfo.environment["ACCOUNTS_TEST_LOG"]

private func code(for email: String) throws -> String {
    let log = try String(contentsOfFile: try #require(liveLog), encoding: .utf8)
    let line = try #require(log.split(separator: "\n").last { $0.contains("code for \(email):") })
    return String(line.suffix(6))
}

private func signIn(_ client: AccountClient, _ email: String, name: String, kind: DeviceKind, device: DeviceKey) async throws -> AccountCredential {
    try await client.start(email: email)
    return try await client.verify(email: email, code: try code(for: email), deviceName: name, kind: kind, key: device.publicKey)
}

private final class Prompts: @unchecked Sendable {
    private let lock = NSLock()
    private var shown: [IntroductionPrompt] = []
    func show(_ prompt: IntroductionPrompt) { lock.withLock { shown.append(prompt) } }
    func next() async -> IntroductionPrompt? {
        for _ in 0..<500 {
            if let first = lock.withLock({ shown.first }) { return first }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }
}

@Test(.enabled(if: liveURL != nil && liveLog != nil))
func aGuestAsksByEmailAndTheOwnersMacLetsItIn() async throws {
    let client = AccountClient(base: try #require(liveURL))
    let run = UUID().uuidString.prefix(8).lowercased()
    let guestDevice = DeviceKey(), macDevice = DeviceKey()
    let guest = try await signIn(client, "guest-\(run)@example.com", name: "Guest MacBook", kind: .mac, device: guestDevice)
    let owner = try await signIn(client, "owner-\(run)@example.com", name: "Owner Mac", kind: .macHost, device: macDevice)

    let pairing = PairingCode(name: "Owner-Mac.local", address: "192.168.1.20", key: .generate())
    try await client.updateDevice(token: owner.token, name: nil, relayID: RelayWire.id(for: pairing.key))
    let profile = try await client.profile(token: owner.token)
    #expect(profile.hosts.first?.relayID == RelayWire.id(for: pairing.key))

    let trusted = TrustedDeviceStore(url: nil)
    let prompts = Prompts()
    let responder = IntroductionResponder(
        service: .init(incoming: { try await client.incoming(token: owner.token, wait: $0) },
                       answer: { try await client.answer(token: owner.token, id: $0, sealed: $1) }),
        code: { pairing }, trusted: trusted, wait: 5)
    responder.onPrompt = prompts.show
    responder.start()
    defer { responder.stop() }

    async let outcome = IntroductionRequester(client: client, device: guestDevice, wait: 5)
        .ask(token: guest.token, target: .email("owner-\(run)@example.com"))
    let prompt = try #require(await prompts.next())
    #expect(prompt.email == "guest-\(run)@example.com")
    #expect(prompt.deviceName == "Guest MacBook")
    #expect(!prompt.own)
    await responder.answer(prompt.id, allow: true)

    #expect(await outcome == .granted(IntroductionGrant(code: pairing, once: false), deviceName: "Owner Mac"))
    #expect(trusted.contains(guestDevice.publicKey))

    // A refusal, and cleaning up after the run.
    trusted.removeAll()
    async let second = IntroductionRequester(client: client, device: guestDevice, wait: 5)
        .ask(token: guest.token, target: .email("owner-\(run)@example.com"))
    for _ in 0..<500 {
        if let pending = try? await client.incoming(token: owner.token, wait: 0).first, pending.id != prompt.id {
            await responder.answer(pending.id, allow: false)
            break
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    #expect(await second == .denied)
    try await client.deleteAccount(token: guest.token)
    try await client.deleteAccount(token: owner.token)
    await #expect(throws: AccountError.signedOut) { try await client.profile(token: owner.token) }
}
