import CoreGraphics
import Foundation
import RemoteClientCore
import RemoteHostCore
import RemoteKit
import Testing

private func streaming(_ states: Box<ClientState>) -> Bool {
    states.all.contains { if case .streaming = $0 { return true } else { return false } }
}

@Test func aGuestGetsInOnceWithoutBeingRemembered() async throws {
    let shared = SharedKey.generate()
    let store = TrustedDeviceStore(url: nil)
    let guests = GuestPasses(unusedLifetime: 60, reconnectGrace: 0.3)
    let server = HostServer(shared: shared, controlPort: 48070, mediaPort: 48071, frameSource: { TickingFrameSource() },
                            inputSink: KeyRecorder(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) },
                            trusted: store, guests: guests)
    let requests = Box<ApprovalRequest>()
    server.onApprovalRequest = { requests.add($0) }
    try server.start(); defer { server.stop() }

    let device = DeviceKey()
    guests.grant(device.publicKey)

    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: device, deviceName: "Guest", controlPort: 48070, mediaPort: 48071)
    client.onState = { states.add($0) }
    client.configure(width: 640, height: 360, fps: 60)
    client.connect()
    #expect(await eventually { streaming(states) })
    #expect(requests.all.isEmpty)
    #expect(!store.contains(device.publicKey))
    #expect(guests.isGuest(device.publicKey))
    client.disconnect()

    // Once the session is over and the moment for coming back has passed, the pass is spent:
    // the same device is a stranger again and the Mac asks.
    #expect(await eventually { !guests.isGuest(device.publicKey) })
    try await Task.sleep(for: .milliseconds(500))
    let later = Box<ClientState>()
    let again = ClientTransport(host: "127.0.0.1", shared: shared, device: device, deviceName: "Guest", controlPort: 48070, mediaPort: 48071)
    again.onState = { later.add($0) }
    again.configure(width: 640, height: 360, fps: 60)
    again.connect()
    #expect(await eventually { requests.all.count == 1 })
    #expect(!streaming(later))
    again.disconnect()
}
