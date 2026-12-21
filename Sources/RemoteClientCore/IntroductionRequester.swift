import Foundation
import RemoteKit

public enum IntroductionOutcome: Equatable, Sendable {
    /// The Mac said yes; `deviceName` is the Mac that answered.
    case granted(IntroductionGrant, deviceName: String)
    case denied
    /// Nobody answered in time. Also how a request to an address without an account ends.
    case unanswered
    case cancelled
    case failed(AccountError)
}

/// Asks, through the account service, to connect to a Mac and waits for its answer.
public struct IntroductionRequester: Sendable {
    private let client: AccountClient
    private let device: DeviceKey
    private let wait: TimeInterval

    public init(client: AccountClient = AccountClient(), device: DeviceKey, wait: TimeInterval = 20) {
        self.client = client
        self.device = device
        self.wait = wait
    }

    public func ask(token: String, target: RequestTarget) async -> IntroductionOutcome {
        let offer = IntroductionOffer()
        do {
            let id = try await client.ask(token: token, target: target, key: offer.publicKey, signature: offer.signature(by: device))
            while true {
                if Task.isCancelled { return .cancelled }
                switch try await client.state(token: token, id: id, wait: wait) {
                case .pending:
                    // The service holds the call while it waits; this only keeps a quick answer from spinning.
                    try? await Task.sleep(for: .milliseconds(200))
                case .denied: return .denied
                case .expired: return .unanswered
                case .accepted(let sealed, let deviceName):
                    guard let grant = try? offer.open(sealed) else { return .failed(.server) }
                    return .granted(grant, deviceName: deviceName)
                }
            }
        } catch let error as AccountError {
            return Task.isCancelled ? .cancelled : .failed(error)
        } catch {
            return Task.isCancelled ? .cancelled : .failed(.server)
        }
    }
}
