import CoreMedia
import Foundation
import RemoteKit
import VideoToolbox

public enum VideoEncoderError: Error { case sessionCreationFailed(OSStatus) }

/// Hardware HEVC encoder tuned for interactive use. Output is Annex B; keyframes carry VPS/SPS/PPS.
public final class VideoEncoder: @unchecked Sendable {
    private let session: VTCompressionSession
    private let output: @Sendable (EncodedFrame) -> Void
    private let lock = NSLock()
    private var nextNumber: UInt32 = 1
    private var keyframeRequested = false
    /// Session creation waits on other system services. Doing that on a Swift concurrency thread
    /// can starve the reply and hang forever, so it happens on this queue instead.
    private static let setupQueue = DispatchQueue(label: "remotemac.encoder-setup", qos: .userInitiated)

    /// Creates an encoder without blocking the caller's thread.
    public static func create(settings: EncoderSettings, output: @escaping @Sendable (EncodedFrame) -> Void) async throws -> VideoEncoder {
        try await withCheckedThrowingContinuation { continuation in
            setupQueue.async { continuation.resume(with: Result { try VideoEncoder(settings: settings, output: output) }) }
        }
    }

    /// Blocks while the system sets the session up; prefer `create` from async code.
    public init(settings: EncoderSettings, output: @escaping @Sendable (EncodedFrame) -> Void) throws {
        self.output = output
        var spec: [CFString: Any] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
        if settings.lowLatencyRateControl { spec[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(settings.size.width), height: Int32(settings.size.height),
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &created)
        guard status == noErr, let created else { throw VideoEncoderError.sessionCreationFailed(status) }
        session = created
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: settings.averageBitRate as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: settings.fps as CFNumber)
        // Keyframes are sent on request only; a periodic one would just cost bitrate.
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 36_000 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    /// The buffer is handed to VideoToolbox as is; nothing is copied here.
    public func encode(_ buffer: CVPixelBuffer, captureTime: UInt64) {
        lock.lock()
        let forceKey = keyframeRequested
        keyframeRequested = false
        lock.unlock()
        let properties = forceKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let pts = CMTime(value: CMTimeValue(captureTime), timescale: 1_000_000_000)
        VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: pts, duration: .invalid,
                                        frameProperties: properties, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard let self, status == noErr, let sample else { return }
            self.emit(sample, captureTime: captureTime)
        }
    }

    /// The next encoded frame is forced to be a keyframe.
    public func requestKeyframe() {
        lock.lock(); keyframeRequested = true; lock.unlock()
    }

    public func invalidate() {
        VTCompressionSessionInvalidate(session)
    }

    private func emit(_ sample: CMSampleBuffer, captureTime: UInt64) {
        guard let block = CMSampleBufferGetDataBuffer(sample), let format = CMSampleBufferGetFormatDescription(sample) else { return }
        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
           let notSync = attachments.first?[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }
        let startCode = Data([0, 0, 0, 1])
        var out = Data()
        var lengthSize: Int32 = 4
        var setCount = 0
        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                           parameterSetSizeOut: nil, parameterSetCountOut: &setCount,
                                                           nalUnitHeaderLengthOut: &lengthSize)
        if isKeyframe {
            for i in 0..<setCount {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                let status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format, parameterSetIndex: i, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                guard status == noErr, let pointer else { continue }
                out.append(startCode)
                out.append(pointer, count: size)
            }
        }
        var total = 0
        var base: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &total, dataPointerOut: &base) == noErr,
              let base else { return }
        let bytes = UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self)
        let prefix = Int(lengthSize)
        var offset = 0
        while offset + prefix <= total {
            var length = 0
            for i in 0..<prefix { length = (length << 8) | Int(bytes[offset + i]) }
            offset += prefix
            guard length > 0, offset + length <= total else { break }
            out.append(startCode)
            out.append(bytes + offset, count: length)
            offset += length
        }
        lock.lock()
        let number = nextNumber
        nextNumber += 1
        lock.unlock()
        output(EncodedFrame(number: number, isKeyframe: isKeyframe, captureTime: captureTime, data: out))
    }
}
