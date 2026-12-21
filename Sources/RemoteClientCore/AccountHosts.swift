import Foundation
import RemoteKit

public extension AccountProfile {
    /// The Macs on the account this device has no code for yet. A saved Mac is recognised by where
    /// it waits at the relay, which both its code and the account know.
    func hostsNotSaved(in saved: [PairingCode]) -> [AccountDevice] {
        let known = Set(saved.map { RelayWire.id(for: $0.key) })
        return hosts.filter { host in
            !host.current && !(host.relayID.map(known.contains) ?? false)
        }
    }
}
