import CoreVideo
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

/// A 420v buffer whose luma changes with `seed`, so consecutive frames differ.
func syntheticBuffer(width: Int, height: Int, seed: Int) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buffer)
    let b = buffer!
    CVPixelBufferLockBaseAddress(b, [])
    for plane in 0..<2 {
        let base = CVPixelBufferGetBaseAddressOfPlane(b, plane)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(b, plane), rows = CVPixelBufferGetHeightOfPlane(b, plane)
        for y in 0..<rows { for x in 0..<stride { base[y * stride + x] = plane == 0 ? UInt8(truncatingIfNeeded: x + y + seed * 9) : 128 } }
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

final class FrameCollector: @unchecked Sendable {
    private let lock = NSLock(); private var frames: [EncodedFrame] = []
    func add(_ f: EncodedFrame) { lock.lock(); frames.append(f); lock.unlock() }
    var all: [EncodedFrame] { lock.lock(); defer { lock.unlock() }; return frames }
    func wait(for count: Int, seconds: Double = 5) async -> [EncodedFrame] {
        let deadline = Date().addingTimeInterval(seconds)
        while all.count < count, Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return all
    }
}

func firstNALType(_ data: Data) -> Int? {
    guard data.count > 5, data.prefix(4) == Data([0, 0, 0, 1]) else { return nil }
    return Int(data[data.startIndex + 4] >> 1) & 0x3F
}

@Test func encoderEmitsKeyframeFirstWithParameterSetsThenDeltas() async throws {
    let collector = FrameCollector()
    let encoder = try await VideoEncoder.create(settings: .make(size: .init(width: 640, height: 360), fps: 60)) { collector.add($0) }
    for i in 1...5 { encoder.encode(syntheticBuffer(width: 640, height: 360, seed: i), captureTime: UInt64(i) * 16_000_000) }
    let frames = await collector.wait(for: 5)
    encoder.invalidate()
    #expect(frames.map(\.number) == [1, 2, 3, 4, 5])
    #expect(frames.first?.isKeyframe == true)
    #expect(frames.first.flatMap { firstNALType($0.data) } == 32)
    #expect(frames.dropFirst().allSatisfy { !$0.isKeyframe })
    #expect(frames.map(\.captureTime) == (1...5).map { UInt64($0) * 16_000_000 })
    #expect(frames.allSatisfy { $0.data.prefix(4) == Data([0, 0, 0, 1]) })
}

@Test func requestKeyframeForcesNextFrameToBeKeyframe() async throws {
    let collector = FrameCollector()
    let encoder = try await VideoEncoder.create(settings: .make(size: .init(width: 640, height: 360), fps: 60)) { collector.add($0) }
    for i in 1...3 { encoder.encode(syntheticBuffer(width: 640, height: 360, seed: i), captureTime: UInt64(i)) }
    _ = await collector.wait(for: 3)
    encoder.requestKeyframe()
    for i in 4...5 { encoder.encode(syntheticBuffer(width: 640, height: 360, seed: i), captureTime: UInt64(i)) }
    let frames = await collector.wait(for: 5)
    encoder.invalidate()
    #expect(frames.map(\.isKeyframe) == [true, false, false, true, false])
}
