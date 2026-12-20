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
///
/// Two frames are collected at a time so packets can overtake each other across a frame boundary.
/// A delta frame is delivered only right after its predecessor; when that chain breaks the
/// reassembler asks for a keyframe, and asks again if the keyframe itself does not arrive.
public struct Reassembler {
    public enum Output: Equatable, Sendable {
        case frame(EncodedFrame)
        case needKeyframe
    }

    /// How many frame numbers may be in progress at once.
    private static let span: UInt32 = 2
    /// Undeliverable frames tolerated after a keyframe request before asking again.
    private static let reaskAfter = 30

    private struct Partial {
        var slots: [Data?]
        var filled = 0
        var isKeyframe: Bool
        var captureTime: UInt64
        var isComplete: Bool { filled == slots.count }
    }

    private var frames: [UInt32: Partial] = [:]
    /// Highest frame number that was delivered or given up on; packets at or below it are ignored.
    private var floor: UInt32?
    private var lastDelivered: UInt32?
    private var askedForKeyframe = false
    private var droppedSinceAsk = 0

    public init() {}

    public mutating func ingest(_ p: VideoPacket) -> [Output] {
        guard p.count > 0, p.index < p.count else { return [] }
        if let floor, p.frame <= floor { return [] }

        var partial = frames[p.frame]
            ?? Partial(slots: Array(repeating: nil, count: Int(p.count)), isKeyframe: p.isKeyframe, captureTime: p.captureTime)
        guard partial.slots.count == Int(p.count), partial.slots[Int(p.index)] == nil else { return [] }
        partial.slots[Int(p.index)] = p.payload
        partial.filled += 1
        frames[p.frame] = partial

        var out: [Output] = []
        // Give up on frames that fell too far behind the newest one.
        while let oldest = frames.keys.min(), let newest = frames.keys.max(), newest - oldest >= Self.span {
            // A keyframe that was seen but not completed is the one we were waiting for: ask again now.
            if frames[oldest]?.isKeyframe == true { askedForKeyframe = false }
            frames[oldest] = nil
            floor = oldest
            out += lostFrame()
        }
        while let oldest = frames.keys.min(), let frame = frames[oldest] {
            if frame.isComplete {
                frames[oldest] = nil
                floor = oldest
                out += finish(number: oldest, frame)
            } else if let key = frames.filter({ $0.key > oldest && $0.value.isComplete && $0.value.isKeyframe }).keys.min() {
                // A complete keyframe makes everything before it irrelevant.
                for number in frames.keys where number < key { frames[number] = nil }
                floor = key - 1
            } else {
                break
            }
        }
        return out
    }

    private mutating func finish(number: UInt32, _ frame: Partial) -> [Output] {
        let followsDelivered = lastDelivered.map { $0 &+ 1 == number } ?? false
        guard frame.isKeyframe || followsDelivered else { return lostFrame() }
        lastDelivered = number
        if frame.isKeyframe { askedForKeyframe = false; droppedSinceAsk = 0 }
        var data = Data()
        for slot in frame.slots { if let slot { data.append(slot) } }
        return [.frame(EncodedFrame(number: number, isKeyframe: frame.isKeyframe, captureTime: frame.captureTime, data: data))]
    }

    private mutating func lostFrame() -> [Output] {
        if !askedForKeyframe {
            askedForKeyframe = true
            droppedSinceAsk = 0
            return [.needKeyframe]
        }
        droppedSinceAsk += 1
        guard droppedSinceAsk >= Self.reaskAfter else { return [] }
        droppedSinceAsk = 0
        return [.needKeyframe]
    }
}
