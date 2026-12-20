import Foundation
import Network
import RemoteKit

/// Where a saved Mac can be reached right now.
public enum HostPresence: Equatable, Sendable {
    /// It answers on this network.
    case local
    /// It is not on this network, but it waits at the relay.
    case remote
    case offline
}

/// Finds out whether a Mac can be reached, without starting a session with it.
public enum PresenceProbe {
    /// Tries the Mac's own addresses and asks the relay, at the same time. Pass no relay to look
    /// on this network only.
    public static func check(_ code: PairingCode, controlPort: UInt16 = 47800, relay: RelayRoute? = .standard,
                             localTimeout: TimeInterval = 1.5, relayTimeout: TimeInterval = 4) async -> HostPresence {
        async let waiting = waitsAtRelay(code.key, relay: relay, timeout: relayTimeout)
        let local = await withTaskGroup(of: Bool.self) { group in
            for host in code.hosts {
                group.addTask { await open(host: host, port: controlPort, send: nil, timeout: localTimeout) != nil }
            }
            for await reached in group where reached {
                group.cancelAll()
                return true
            }
            return false
        }
        if local { return .local }
        return await waiting ? .remote : .offline
    }

    private static func waitsAtRelay(_ key: SharedKey, relay: RelayRoute?, timeout: TimeInterval) async -> Bool {
        guard let relay else { return false }
        let ask = RelayWire.preamble(role: .probe, id: RelayWire.id(for: key))
        return await open(host: relay.host, port: relay.tcpPort, send: ask, timeout: timeout)?.first == 1
    }

    /// Opens a connection and closes it again. With nothing to send, an open connection is the
    /// answer (empty data); otherwise the answer is the first bytes that come back. Nil when it fails.
    private static func open(host: String, port: UInt16, send: Data?, timeout: TimeInterval) async -> Data? {
        guard let port = NWEndpoint.Port(rawValue: port) else { return nil }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "remote-mac.presence")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
            var finished = false
            func finish(_ result: Data?) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let send else { return finish(Data()) }
                    connection.send(content: send, completion: .contentProcessed { _ in })
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { data, _, _, _ in finish(data) }
                case .failed, .waiting:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}
