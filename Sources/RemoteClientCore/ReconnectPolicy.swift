import Foundation

/// Decides whether a session that just ended should be tried again, and after how long.
///
/// Only a session that had a picture and then lost the network is retried. Anything the Mac
/// decided — busy, refused, wrong key, the person there ending it — is final.
public struct ReconnectPolicy: Sendable {
    public static let defaultDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(3), .seconds(5), .seconds(8), .seconds(10)]

    private let delays: [Duration]
    private var established = false
    /// How many retries have been started since the picture was last seen.
    public private(set) var attempt = 0

    public init(delays: [Duration] = ReconnectPolicy.defaultDelays) { self.delays = delays }

    /// The picture arrived: the session is worth getting back if it drops.
    public mutating func streamed() {
        established = true
        attempt = 0
    }

    /// Forget the session, e.g. when the person disconnects or gives up.
    public mutating func reset() {
        established = false
        attempt = 0
    }

    /// How long to wait before connecting again, or nil to stop and show why the session ended.
    public mutating func nextDelay(afterEnd message: String) -> Duration? {
        let network = message == ClientTransport.lostMessage || message == ClientTransport.unreachableMessage
        guard established, network, attempt < delays.count else {
            reset()
            return nil
        }
        defer { attempt += 1 }
        return delays[attempt]
    }
}
