import CoreMedia
import Foundation
import Testing
import VideoToolbox
import RemoteKit
import RemoteHostCore
import RemoteClientCore

@Test func builderMakesDecodableSamplesFromEncoderOutput() async throws {
    let frames = Box<EncodedFrame>()
    let encoder = try await VideoEncoder.create(settings: .make(size: .init(width: 640, height: 360), fps: 60)) { frames.add($0) }
    for i in 1...3 { encoder.encode(e2eBuffer(width: 640, height: 360, seed: i), captureTime: UInt64(i)) }
    #expect(await eventually { frames.all.count == 3 })
    encoder.invalidate()

    var builder = HEVCSampleBuilder()
    let samples = try frames.all.compactMap { try builder.sampleBuffer(for: $0) }
    #expect(samples.count == 3)
    let format = try #require(CMSampleBufferGetFormatDescription(samples[0]))
    let dims = CMVideoFormatDescriptionGetDimensions(format)
    #expect(dims.width == 640); #expect(dims.height == 360)

    var session: VTDecompressionSession?
    #expect(VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                         imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &session) == noErr)
    let decoder = try #require(session)
    let decoded = Box<Int>()
    for sample in samples {
        let status = VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            if status == noErr, let image { decoded.add(CVPixelBufferGetWidth(image)) }
        }
        #expect(status == noErr)
    }
    VTDecompressionSessionWaitForAsynchronousFrames(decoder)
    VTDecompressionSessionInvalidate(decoder)
    #expect(decoded.all == [640, 640, 640])
}

@Test func clientReceivesDecodableFramesOverLoopback() async throws {
    let shared = SharedKey.generate()
    let server = makeLoopbackServer(shared, port: 47950)
    try server.start(); defer { server.stop() }
    let frames = Box<EncodedFrame>(), states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47950, mediaPort: 47951)
    client.onFrame = { frames.add($0) }; client.onState = { states.add($0) }
    client.configure(width: 1280, height: 800, fps: 60)
    client.connect()
    #expect(await eventually { frames.all.count >= 30 })
    client.disconnect()
    #expect(states.all.contains(.streaming(PixelSize(width: 1280, height: 720))))
    #expect(frames.all.first?.isKeyframe == true)
    var builder = HEVCSampleBuilder()
    #expect(try frames.all.allSatisfy { try builder.sampleBuffer(for: $0) != nil })
}

@Test func keyPressReachesHostSink() async throws {
    let shared = SharedKey.generate(); let recorder = KeyRecorder()
    let server = makeLoopbackServer(shared, port: 47960, sink: recorder)
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47960, mediaPort: 47961)
    client.onState = { states.add($0) }
    client.configure(width: 640, height: 360, fps: 30)
    client.connect()
    #expect(await eventually { states.all.contains { if case .streaming = $0 { return true } else { return false } } })
    client.send(.key(code: 12, down: true, flags: 0))
    #expect(await eventually { recorder.keys == [12] })
    client.disconnect()
}

@Test func wrongKeyEndsWithWrongKeyMessage() async throws {
    let server = makeLoopbackServer(.generate(), port: 47970)
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: .generate(), device: DeviceKey(), deviceName: "Test", controlPort: 47970, mediaPort: 47971)
    client.onState = { states.add($0) }
    client.connect()
    #expect(await eventually { states.all.last == .ended("Anahtar yanlış") })
}

@Test func unreachableHostEndsWithUnreachableMessage() async {
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: .generate(), device: DeviceKey(), deviceName: "Test", controlPort: 47990, mediaPort: 47991)
    client.onState = { states.add($0) }
    client.connect()
    #expect(await eventually { states.all.last == .ended("Mac'e ulaşılamıyor") })
}

@Test func secondClientSeesBusyMessage() async throws {
    let shared = SharedKey.generate()
    let server = makeLoopbackServer(shared, port: 47980)
    try server.start(); defer { server.stop() }
    let firstStates = Box<ClientState>(), secondStates = Box<ClientState>()
    let first = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47980, mediaPort: 47981)
    first.onState = { firstStates.add($0) }
    first.configure(width: 640, height: 360, fps: 30)
    first.connect()
    #expect(await eventually { firstStates.all.contains { if case .streaming = $0 { return true } else { return false } } })
    let second = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47980, mediaPort: 47981)
    second.onState = { secondStates.add($0) }
    second.connect()
    #expect(await eventually { secondStates.all.last == .ended("Başka bir cihaz bağlı") })
    first.disconnect()
}

@Test func hostThatGoesSilentEndsTheSessionWithLostMessage() async throws {
    let shared = SharedKey.generate()
    let host = try SilentHost(shared: shared, port: 47996); defer { host.stop() }
    try? await Task.sleep(for: .milliseconds(100))
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47996, mediaPort: 47997, idleTimeout: 0.6)
    client.onState = { states.add($0) }
    client.connect()
    #expect(await eventually { states.all.last == .ended("Bağlantı kesildi") })
    #expect(states.all.contains(.connected))
}

@Test func releasingHeldInputSendsKeyUpToTheHost() async throws {
    let shared = SharedKey.generate(); let recorder = KeyRecorder()
    let server = makeLoopbackServer(shared, port: 47986, sink: recorder)
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47986, mediaPort: 47987)
    client.onState = { states.add($0) }
    client.configure(width: 640, height: 360, fps: 30)
    client.connect()
    #expect(await eventually { states.all.contains { if case .streaming = $0 { return true } else { return false } } })
    client.send(.key(code: 55, down: true, flags: 0x10_0000))
    client.releaseHeldInput()
    #expect(await eventually { recorder.ups == [55] })
    client.disconnect()
}

@Test func aNewDeviceWaitsForApprovalThenStreams() async throws {
    let shared = SharedKey.generate()
    let store = TrustedDeviceStore(url: nil)
    let server = HostServer(shared: shared, controlPort: 47946, mediaPort: 47947, frameSource: { TickingFrameSource() },
                            inputSink: KeyRecorder(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) }, trusted: store)
    let requests = Box<ApprovalRequest>()
    server.onApprovalRequest = { requests.add($0) }
    try server.start(); defer { server.stop() }

    let device = DeviceKey()
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: device, deviceName: "Selamet'in iPhone'u",
                                 controlPort: 47946, mediaPort: 47947)
    client.onState = { states.add($0) }
    client.configure(width: 640, height: 360, fps: 60)
    client.connect()

    #expect(await eventually { requests.all.count == 1 })
    let request = try #require(requests.all.first)
    #expect(request.device.name == "Selamet'in iPhone'u")
    // Both screens show the same code, and nothing streams while waiting.
    #expect(await eventually { states.all.contains(.awaitingApproval(code: request.code)) })
    try? await Task.sleep(for: .milliseconds(300))
    #expect(!states.all.contains { if case .streaming = $0 { return true } else { return false } })

    server.answer(request.id, allow: true)
    #expect(await eventually { states.all.contains { if case .streaming = $0 { return true } else { return false } } })
    #expect(store.contains(device.publicKey))
    client.disconnect()
}

@Test func aRefusedDeviceSeesTheRefusalMessage() async throws {
    let shared = SharedKey.generate()
    let server = HostServer(shared: shared, controlPort: 47942, mediaPort: 47943, frameSource: { TickingFrameSource() },
                            inputSink: KeyRecorder(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) },
                            trusted: TrustedDeviceStore(url: nil))
    server.onApprovalRequest = { [weak server] in server?.answer($0.id, allow: false) }
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47942, mediaPort: 47943)
    client.onState = { states.add($0) }
    client.connect()
    #expect(await eventually { states.all.contains(.ended(ClientTransport.message(for: .denied))) })
}

final class LoopbackPasteboard: TextPasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var value: String?
    var changeCount: Int { lock.lock(); defer { lock.unlock() }; return count }
    func text() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func setText(_ text: String) { lock.lock(); value = text; count += 1; lock.unlock() }
}

@Test func copiedTextTravelsBothWaysDuringASession() async throws {
    let shared = SharedKey.generate()
    let macBoard = LoopbackPasteboard()
    let server = HostServer(shared: shared, controlPort: 47944, mediaPort: 47945, frameSource: { TickingFrameSource() },
                            inputSink: KeyRecorder(), displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) },
                            pasteboard: macBoard)
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>(), copied = Box<String>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47944, mediaPort: 47945)
    client.onState = { states.add($0) }; client.onClipboard = { copied.add($0) }
    client.configure(width: 640, height: 360, fps: 60)
    client.connect()
    #expect(await eventually { states.all.contains { if case .streaming = $0 { return true } else { return false } } })

    client.send(.clipboard("istemciden"))
    #expect(await eventually { macBoard.text() == "istemciden" })
    macBoard.setText("mac'ten")
    #expect(await eventually { copied.all == ["mac'ten"] })
    client.disconnect()
}

@Test func aQualityChosenOnTheClientShapesTheStream() async throws {
    let shared = SharedKey.generate()
    let server = makeLoopbackServer(shared, port: 47926)
    try server.start(); defer { server.stop() }
    let states = Box<ClientState>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47926, mediaPort: 47927)
    client.onState = { states.add($0) }
    client.setQuality(.smooth)
    client.configure(width: 1280, height: 720, fps: 60)
    client.connect()
    // Chosen before connecting: the first picture is already the smaller one.
    #expect(await eventually { states.all.contains(.streaming(PixelSize(width: 960, height: 540))) })
    #expect(!states.all.contains(.streaming(PixelSize(width: 1280, height: 720))))
    client.setQuality(.balanced)
    #expect(await eventually { states.all.contains(.streaming(PixelSize(width: 1280, height: 720))) })
    client.disconnect()
}

@Test func theMacsSoundReachesAClientThatWantsIt() async throws {
    let shared = SharedKey.generate()
    let server = makeLoopbackServer(shared, port: 47922)
    try server.start(); defer { server.stop() }
    let sound = Box<AudioPacket>(), frames = Box<EncodedFrame>()
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Test", controlPort: 47922, mediaPort: 47923)
    client.onAudio = { sound.add($0) }; client.onFrame = { frames.add($0) }
    client.configure(width: 1280, height: 720, fps: 60)
    client.connect()
    // Not asked for: pictures come, sound does not.
    #expect(await eventually { frames.all.count >= 20 })
    #expect(sound.all.isEmpty)
    client.setAudio(enabled: true)
    #expect(await eventually { sound.all.count >= 10 })
    let numbers = sound.all.map(\.number)
    #expect(numbers == numbers.sorted())
    let decoder = try AudioDecoder()
    #expect(try sound.all.prefix(5).reduce(0) { $0 + (try decoder.decode($1.payload).count) } > 0)
    client.disconnect()
}

@Test func theServerSaysWhoConnectedAndWhenTheyLeft() async throws {
    let shared = SharedKey.generate()
    let server = makeLoopbackServer(shared, port: 47924)
    let names = Box<String?>()
    server.onClientChange = { names.add($0?.name) }
    try server.start(); defer { server.stop() }
    let client = ClientTransport(host: "127.0.0.1", shared: shared, device: DeviceKey(), deviceName: "Deneme cihazı", controlPort: 47924, mediaPort: 47925)
    client.connect()
    #expect(await eventually { names.all == ["Deneme cihazı"] })
    client.disconnect()
    #expect(await eventually { names.all == ["Deneme cihazı", nil] })
}
