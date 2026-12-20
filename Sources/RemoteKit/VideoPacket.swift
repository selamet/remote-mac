import Foundation

/// One compressed video frame as produced by the encoder.
public struct EncodedFrame: Equatable, Sendable {
    public var number: UInt32
    public var isKeyframe: Bool
    /// Host monotonic clock, nanoseconds.
    public var captureTime: UInt64
    /// Annex B byte stream; keyframes start with VPS/SPS/PPS.
    public var data: Data

    public init(number: UInt32, isKeyframe: Bool, captureTime: UInt64, data: Data) {
        self.number = number; self.isKeyframe = isKeyframe; self.captureTime = captureTime; self.data = data
    }
}

/// One datagram's worth of a frame. Header: frame u32, index u16, count u16, flags u8, captureTime u64.
public struct VideoPacket: Equatable, Sendable {
    public static let headerSize = 17

    public var frame: UInt32
    public var index: UInt16
    public var count: UInt16
    public var isKeyframe: Bool
    public var captureTime: UInt64
    public var payload: Data

    public init(frame: UInt32, index: UInt16, count: UInt16, isKeyframe: Bool, captureTime: UInt64, payload: Data) {
        self.frame = frame; self.index = index; self.count = count
        self.isKeyframe = isKeyframe; self.captureTime = captureTime; self.payload = payload
    }

    public func encoded() -> Data {
        var w = ByteWriter()
        w.u32(frame); w.u16(index); w.u16(count); w.u8(isKeyframe ? 1 : 0); w.u64(captureTime); w.bytes(payload)
        return w.data
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        frame = try r.u32(); index = try r.u16(); count = try r.u16()
        isKeyframe = try r.u8() & 1 == 1
        captureTime = try r.u64()
        payload = r.rest()
    }
}

public enum Packetizer {
    /// Splits a frame into packets whose payloads are at most `maxPayload` bytes. An empty frame yields nothing.
    public static func packets(for frame: EncodedFrame, maxPayload: Int) -> [VideoPacket] {
        precondition(maxPayload > 0)
        let total = (frame.data.count + maxPayload - 1) / maxPayload
        precondition(total <= Int(UInt16.max), "frame too large to packetize")
        return (0..<total).map { i in
            let start = frame.data.startIndex + i * maxPayload
            let end = min(start + maxPayload, frame.data.endIndex)
            return VideoPacket(frame: frame.number, index: UInt16(i), count: UInt16(total), isKeyframe: frame.isKeyframe,
                               captureTime: frame.captureTime, payload: Data(frame.data[start..<end]))
        }
    }
}

/// Rebuilds frames from packets that may arrive reordered, duplicated or not at all.
/// Only the newest frame is collected; a delta frame is delivered only right after its predecessor.
public struct Reassembler {
    public enum Output: Equatable, Sendable {
        case frame(EncodedFrame)
        case needKeyframe
    }

    private var currentFrame: UInt32?
    private var slots: [Data?] = []
    private var filled = 0
    private var currentIsKey = false
    private var currentCaptureTime: UInt64 = 0
    /// Highest frame number that was completed or abandoned; older packets are ignored.
    private var floor: UInt32?
    private var lastDelivered: UInt32?
    private var askedForKeyframe = false

    public init() {}

    public mutating func ingest(_ p: VideoPacket) -> [Output] {
        guard p.count > 0, p.index < p.count else { return [] }
        if let floor, p.frame <= floor { return [] }
        if let currentFrame {
            if p.frame < currentFrame { return [] }
            if p.frame > currentFrame { begin(p) }
            else if slots.count != Int(p.count) { return [] }
        } else {
            begin(p)
        }
        let i = Int(p.index)
        guard slots[i] == nil else { return [] }
        slots[i] = p.payload
        filled += 1
        guard filled == slots.count else { return [] }
        return complete()
    }

    private mutating func begin(_ p: VideoPacket) {
        currentFrame = p.frame
        slots = Array(repeating: nil, count: Int(p.count))
        filled = 0
        currentIsKey = p.isKeyframe
        currentCaptureTime = p.captureTime
    }

    private mutating func complete() -> [Output] {
        guard let number = currentFrame else { return [] }
        let isKey = currentIsKey
        var data = Data()
        for slot in slots { if let slot { data.append(slot) } }
        currentFrame = nil; slots = []; filled = 0
        floor = number

        let followsDelivered = lastDelivered.map { $0 &+ 1 == number } ?? false
        if isKey || followsDelivered {
            lastDelivered = number
            if isKey { askedForKeyframe = false }
            return [.frame(EncodedFrame(number: number, isKeyframe: isKey, captureTime: currentCaptureTime, data: data))]
        }
        if askedForKeyframe { return [] }
        askedForKeyframe = true
        return [.needKeyframe]
    }
}
