import CoreGraphics
import CoreVideo
import Foundation
import Network
import RemoteKit
import RemoteHostCore
import RemoteClientCore

func e2eBuffer(width: Int, height: Int, seed: Int) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buffer)
    let b = buffer!
    CVPixelBufferLockBaseAddress(b, [])
    for plane in 0..<2 {
        let base = CVPixelBufferGetBaseAddressOfPlane(b, plane)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(b, plane), rows = CVPixelBufferGetHeightOfPlane(b, plane)
        // One memset per row keeps this fast enough for 60 fps in a debug build.
        for y in 0..<rows { memset(base + y * stride, plane == 0 ? Int32((y / 8 + seed * 9) & 0xFF) : 128, stride) }
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

/// Emits a synthetic frame every 16 ms while started.
final class TickingFrameSource: FrameSource, @unchecked Sendable {
    private let lock = NSLock(); private var task: Task<Void, Never>?
    var displaySize: PixelSize { get async throws { PixelSize(width: 1280, height: 720) } }
    func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws {
        let t = Task {
            var seed = 0
            while !Task.isCancelled {
                seed += 1
                handler(.frame(e2eBuffer(width: size.width, height: size.height, seed: seed), captureTime: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)))
                // A little sound with every frame, as a real capture delivers.
                handler(.audio([Float](repeating: 0.25, count: 2 * 800), captureTime: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        lock.lock(); task = t; lock.unlock()
    }
    func reconfigure(size: PixelSize, fps: Int) async throws {}
    func stop() async { lock.lock(); task?.cancel(); task = nil; lock.unlock() }
}

final class KeyRecorder: InputSink, @unchecked Sendable {
    private let lock = NSLock(); private var _keys: [UInt16] = [], _ups: [UInt16] = []
    var keys: [UInt16] { lock.lock(); defer { lock.unlock() }; return _keys }
    var ups: [UInt16] { lock.lock(); defer { lock.unlock() }; return _ups }
    func key(code: UInt16, down: Bool, flags: UInt32) { lock.lock(); if down { _keys.append(code) } else { _ups.append(code) }; lock.unlock() }
    func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8) {}
    func pointer(to point: CGPoint) {}
    func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) {}
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var items: [T] = []
    func add(_ item: T) { lock.lock(); items.append(item); lock.unlock() }
    var all: [T] { lock.lock(); defer { lock.unlock() }; return items }
}

func eventually(_ seconds: Double = 4, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}

func makeLoopbackServer(_ shared: SharedKey, port: UInt16, sink: InputSink = KeyRecorder()) -> HostServer {
    HostServer(shared: shared, controlPort: port, mediaPort: port + 1, frameSource: { TickingFrameSource() }, inputSink: sink,
               displayBounds: { CGRect(x: 0, y: 0, width: 1280, height: 720) })
}

/// Completes the handshake, lets the device in, and then never says another word, like a Mac that fell asleep.
final class SilentHost: @unchecked Sendable {
    private let listener: NWListener
    private var connections: [NWConnection] = []
    init(shared: SharedKey, port: UInt16) throws {
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] connection in
            self?.connections.append(connection)
            connection.start(queue: .global())
            var framer = MessageFramer()
            var sealer: PacketSealer?
            var seen = 0
            func read() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
                    for payload in (data.flatMap { try? framer.append($0) }) ?? [] {
                        if case let .hello(_, clientNonce)? = try? ControlMessage(decoding: payload) {
                            let hostNonce = Data(repeating: 7, count: 32)
                            let keys = SessionKeys(shared: shared, clientNonce: clientNonce, hostNonce: hostNonce)
                            connection.send(content: MessageFramer.frame(ControlMessage.helloAck(hostNonce: hostNonce, proof: keys.hostProof()).encoded()),
                                            completion: .contentProcessed { _ in })
                            sealer = keys.sealer(.hostToClient, control: true)
                        }
                        seen += 1
                        // hello, proof, identify: after the third the device is welcomed.
                        if seen == 3, var s = sealer {
                            connection.send(content: MessageFramer.frame(s.seal(ControlMessage.welcome.encoded())), completion: .contentProcessed { _ in })
                        }
                    }
                    if !complete, error == nil { read() }
                }
            }
            read()
        }
        listener.start(queue: .global())
    }
    func stop() { listener.cancel(); connections.forEach { $0.cancel() } }
}
