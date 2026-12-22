import Combine
import Foundation
import RemoteControlCore
import RemoteHostCore

/// The local control socket: the `remote-mac` command drives sharing through it. Only this user can open it,
/// and it offers nothing the menu bar panel does not.
@MainActor
final class HostControl {
    private let model: HostModel
    private var server: ControlServer?
    private var changes: AnyCancellable?

    init(model: HostModel) { self.model = model }

    func start() {
        let server = ControlServer { [weak self] request in
            await MainActor.run { [weak self] in self?.handle(request) }
                ?? ControlReply(ok: false, error: "Remote Mac is quitting", status: .quitting)
        }
        do {
            try server.start()
        } catch {
            return
        }
        self.server = server
        // Watchers hear the state shortly after each change, once the change has settled.
        changes = model.objectWillChange.merge(with: AppUpdates.shared.objectWillChange)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.server?.publish(self.snapshot())
            }
    }

    func stop() {
        changes = nil
        server?.stop()
        server = nil
    }

    func snapshot() -> HostSnapshot {
        let code = model.pairingCode
        return HostSnapshot(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            sharing: model.sharing,
            screenRecording: model.screenRecordingGranted,
            accessibility: model.accessibilityGranted,
            listening: model.listening,
            problem: model.problemInEnglish,
            name: code?.name,
            address: code?.address,
            link: model.sharing && model.ready ? code?.webString : nil,
            qr: model.sharing && model.ready ? code?.string : nil,
            session: zip(model.connectedDevice, model.connectedSince).map { .init(device: $0, since: $1) },
            pending: model.approvals.map { .init(id: $0.id.uuidString.lowercased(), device: $0.device.name, code: $0.code) }
                + model.introductions.map { .init(id: $0.id, device: "\($0.deviceName) (\($0.email))", code: "") },
            trusted: model.trustedDevices.map { .init(id: $0.id, name: $0.name, added: $0.added) },
            update: AppUpdates.shared.available?.version)
    }

    func handle(_ request: ControlRequest) -> ControlReply {
        var error: String?
        switch request.command {
        case .status, .watch:
            break
        case .start:
            model.sharing = true
        case .stop:
            model.sharing = false
        case .allow, .deny:
            error = answer(request.argument, allow: request.command == .allow)
        case .forget:
            error = forget(request.argument)
        case .disconnect:
            if model.connectedDevice == nil { error = "No device is connected" } else { model.disconnectClient() }
        case .permissions:
            if model.ready {
                error = "Both permissions are already on"
            } else {
                if !model.screenRecordingGranted { model.requestScreenRecording() }
                if !model.accessibilityGranted { model.requestAccessibility() }
            }
        case .newKey:
            if model.sharing && model.ready { model.regenerateKey() } else { error = "Sharing is not on" }
        }
        return ControlReply(ok: error == nil, error: error, status: snapshot())
    }

    /// The oldest waiting device without an id; otherwise the one whose id starts with it.
    private func answer(_ id: String?, allow: Bool) -> String? {
        let wanted = id?.lowercased()
        func matches(_ candidate: String) -> Bool { wanted.map { candidate.lowercased().hasPrefix($0) } ?? true }
        if let request = model.approvals.first(where: { matches($0.id.uuidString) }) {
            model.answer(request, allow: allow)
            return nil
        }
        if let prompt = model.introductions.first(where: { matches($0.id) }) {
            model.answer(prompt, allow: allow)
            return nil
        }
        return id == nil ? "No device is waiting" : "No waiting device has that id"
    }

    /// By id prefix or by exact name; refuses when that could mean more than one device.
    private func forget(_ key: String?) -> String? {
        guard let key = key?.trimmingCharacters(in: .whitespaces), !key.isEmpty else { return "Name the device to forget" }
        let byName = model.trustedDevices.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
        let found = byName.isEmpty ? model.trustedDevices.filter { $0.id.hasPrefix(key.lowercased()) } : byName
        guard let device = found.first else { return "No trusted device is called that" }
        guard found.count == 1 else { return "More than one device matches; use its id from remote-mac devices" }
        model.removeTrusted(device)
        return nil
    }
}

private extension HostSnapshot {
    static let quitting = HostSnapshot(version: "", sharing: false, screenRecording: false, accessibility: false, listening: false)
}

private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
