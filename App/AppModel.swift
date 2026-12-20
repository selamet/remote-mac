import CoreMedia
import RemoteClientCore
import RemoteKit
import SwiftUI
import UIKit

/// Builds sample buffers on the transport's queue and counts frames.
private final class FramePipeline: @unchecked Sendable {
    private var builder = HEVCSampleBuilder()
    private let lock = NSLock()
    private var count = 0

    func sample(for frame: EncodedFrame) -> CMSampleBuffer? {
        lock.lock(); count += 1; lock.unlock()
        return try? builder.sampleBuffer(for: frame)
    }

    func takeCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = count
        count = 0
        return n
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Screen: Equatable { case welcome, scanning, connecting, awaitingApproval(String), session, ended(String) }

    private static let keychainService = "com.selametsamli.remotemac.ios"
    private static let nameKey = "pairing.name", addressKey = "pairing.address"

    @Published private(set) var screen = Screen.welcome
    @Published private(set) var saved: PairingCode?
    @Published private(set) var framesPerSecond = 0
    @Published private(set) var latencyMs: Double?
    @Published private(set) var pictureSize: PixelSize?

    let video = VideoView()
    private var transport: ClientTransport?
    private var pipeline = FramePipeline()
    private var statsTimer: Timer?
    private var remainingHosts: [String] = []
    private var current: PairingCode?

    init() {
        if let name = UserDefaults.standard.string(forKey: Self.nameKey),
           let key = try? KeyStore.load(service: Self.keychainService) {
            saved = PairingCode(name: name, address: UserDefaults.standard.string(forKey: Self.addressKey), key: key)
        }
        video.onPixelSizeChange = { [weak self] size in
            self?.transport?.configure(width: size.width, height: size.height, fps: 60)
        }
        video.onControl = { [weak self] in self?.transport?.send($0) }
        video.onInput = { [weak self] in self?.transport?.sendInput($0) }
        video.onNeedsKeyframe = { [weak self] in self?.transport?.send(.requestKeyframe) }
    }

    var hostName: String { current?.name ?? saved?.name ?? "" }

    func startScanning() { screen = .scanning }
    func cancel() {
        transport?.disconnect()
        stop()
        screen = .welcome
    }

    /// Text from a scanned QR code. Returns false when it is not a Remote Mac code.
    @discardableResult
    func scanned(_ text: String) -> Bool {
        guard screen == .scanning, let code = PairingCode(string: text) else { return false }
        connect(to: code)
        return true
    }

    /// A pairing link opened from outside the app (shared from the Mac, or scanned with the Camera).
    func open(_ url: URL) {
        guard let code = PairingCode(string: url.absoluteString) else { return }
        if screen != .welcome, screen != .scanning {
            transport?.disconnect()
            stop()
        }
        connect(to: code)
    }

    func connectToSaved() {
        if let saved { connect(to: saved) }
    }

    func reconnect() {
        if let current { connect(to: current) }
    }

    func connect(to code: PairingCode) {
        current = code
        remainingHosts = code.hosts
        screen = .connecting
        tryNextHost()
    }

    private func tryNextHost() {
        guard let code = current, !remainingHosts.isEmpty else { return }
        let host = remainingHosts.removeFirst()
        let pipeline = FramePipeline()
        self.pipeline = pipeline
        // This phone's own identity; the Mac asks for approval the first time it sees it.
        guard let device = try? DeviceKeyStore.loadOrCreate(service: Self.keychainService) else {
            stop()
            screen = .ended("Bu cihazın kimliği kaydedilemedi")
            return
        }
        let transport = ClientTransport(host: host, shared: code.key, device: device, deviceName: UIDevice.current.name, connectTimeout: 4)
        let video = self.video
        transport.onFrame = { [weak transport] frame in
            guard let sample = pipeline.sample(for: frame) else { return }
            DispatchQueue.main.async {
                video.enqueue(sample)
                transport?.frameDisplayed(captureTime: frame.captureTime)
            }
        }
        transport.onState = { [weak self, weak transport] state in
            Task { @MainActor in
                guard let self, let transport, self.transport === transport else { return }
                self.apply(state)
            }
        }
        self.transport = transport
        video.flush()
        let size = initialPixelSize()
        transport.configure(width: size.width, height: size.height, fps: 60)
        transport.connect()
        startStats()
    }

    /// The phone is used sideways to watch a Mac, so ask for the screen's long side as the width.
    private func initialPixelSize() -> PixelSize {
        let drawable = video.pixelSize
        if drawable.width > 0, drawable.height > 0 { return drawable }
        let bounds = UIScreen.main.nativeBounds.size
        return PixelSize(width: Int(max(bounds.width, bounds.height)), height: Int(min(bounds.width, bounds.height)))
    }

    private func apply(_ state: ClientState) {
        switch state {
        case .connecting:
            break
        case let .awaitingApproval(code):
            // The Mac answered, so this address works; no need to try the others.
            remainingHosts = []
            screen = .awaitingApproval(code)
        case .connected:
            if case .awaitingApproval = screen { screen = .connecting }
            remember()
        case let .streaming(size):
            pictureSize = size
            video.pictureSize = size
            screen = .session
            UIApplication.shared.isIdleTimerDisabled = true
        case let .ended(message):
            // The address in the code may be stale; the name may still work.
            if screen == .connecting, message == ClientTransport.unreachableMessage, !remainingHosts.isEmpty {
                transport = nil
                return tryNextHost()
            }
            stop()
            screen = .ended(message)
        }
    }

    private func remember() {
        guard let current else { return }
        UserDefaults.standard.set(current.name, forKey: Self.nameKey)
        UserDefaults.standard.set(current.address, forKey: Self.addressKey)
        try? KeyStore.save(current.key, service: Self.keychainService)
        saved = current
    }

    func disconnect() {
        transport?.disconnect()
        stop()
        screen = .welcome
    }

    func giveUp() { screen = .welcome }

    func releaseHeldInput() { transport?.releaseHeldInput() }

    private func stop() {
        transport = nil
        statsTimer?.invalidate()
        statsTimer = nil
        framesPerSecond = 0
        latencyMs = nil
        pictureSize = nil
        video.flush()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func startStats() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.framesPerSecond = self.pipeline.takeCount()
                self.latencyMs = self.transport?.latency.p50Ms
            }
        }
    }
}
