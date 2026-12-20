import CoreMedia
import Foundation
import RemoteKit

public enum HEVCSampleBuilderError: Error { case status(OSStatus) }

/// Turns Annex B frames from the host into sample buffers a display layer or decoder accepts.
public struct HEVCSampleBuilder {
    private var format: CMVideoFormatDescription?
    private var parameterSets: [Data] = []

    public init() {}

    /// Splits on 3- and 4-byte start codes. Data without a start code yields nothing.
    public static func nalUnits(in data: Data) -> [Data] {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Data] in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var units: [Data] = []
            var start: Int?
            var i = 0
            while i + 2 < n {
                if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                    if let s = start {
                        var end = i
                        if end > s, bytes[end - 1] == 0 { end -= 1 }   // the zero belongs to a 4-byte start code
                        if end > s { units.append(Data(bytes[s..<end])) }
                    }
                    start = i + 3
                    i += 3
                } else {
                    i += 1
                }
            }
            if let s = start, s < n { units.append(Data(bytes[s..<n])) }
            return units
        }
    }

    /// Returns nil until a keyframe has supplied the parameter sets.
    public mutating func sampleBuffer(for frame: EncodedFrame) throws -> CMSampleBuffer? {
        var sets: [Int: Data] = [:]
        var payload = Data(capacity: frame.data.count + 16)
        for unit in Self.nalUnits(in: frame.data) {
            guard let first = unit.first else { continue }
            let type = Int(first >> 1) & 0x3F
            if (32...34).contains(type) { sets[type] = unit; continue }   // VPS, SPS, PPS
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { payload.append(contentsOf: $0) }
            payload.append(unit)
        }
        if let vps = sets[32], let sps = sets[33], let pps = sets[34] {
            let new = [vps, sps, pps]
            if format == nil || new != parameterSets {
                format = try Self.makeFormat(new)
                parameterSets = new
            }
        }
        guard let format, !payload.isEmpty else { return nil }

        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: payload.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: payload.count, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block)
        guard status == noErr, let block else { throw HEVCSampleBuilderError.status(status) }
        status = payload.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: payload.count)
        }
        guard status == noErr else { throw HEVCSampleBuilderError.status(status) }

        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(frame.captureTime), timescale: 1_000_000_000),
                                        decodeTimeStamp: .invalid)
        var size = payload.count
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                           sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                           sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw HEVCSampleBuilderError.status(status) }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            let yes = Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            // Show each frame as soon as it is decoded; there is no playback clock.
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), yes)
            if !frame.isKeyframe {
                CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(), yes)
            }
        }
        return sample
    }

    private static func makeFormat(_ sets: [Data]) throws -> CMVideoFormatDescription {
        let arrays = sets.map { [UInt8]($0) }
        var format: CMVideoFormatDescription?
        let status = arrays[0].withUnsafeBufferPointer { a in
            arrays[1].withUnsafeBufferPointer { b in
                arrays[2].withUnsafeBufferPointer { c in
                    let pointers = [a.baseAddress!, b.baseAddress!, c.baseAddress!]
                    let sizes = [a.count, b.count, c.count]
                    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: 3, parameterSetPointers: pointers,
                        parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
                }
            }
        }
        guard status == noErr, let format else { throw HEVCSampleBuilderError.status(status) }
        return format
    }
}
