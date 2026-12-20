import AVFoundation
import CoreMedia

/// Turns captured sound into the one shape the encoder takes: interleaved stereo floats.
public enum AudioSamples {
    public static func interleavedStereo(from buffer: AVAudioPCMBuffer) -> [Float]? {
        guard buffer.format.commonFormat == .pcmFormatFloat32, let channels = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength), count = Int(buffer.format.channelCount)
        guard frames > 0, count > 0 else { return nil }
        var out = [Float](repeating: 0, count: frames * 2)
        if buffer.format.isInterleaved {
            let source = channels[0]
            for frame in 0..<frames {
                out[frame * 2] = source[frame * count]
                out[frame * 2 + 1] = source[frame * count + min(1, count - 1)]
            }
        } else {
            let left = channels[0], right = channels[min(1, count - 1)]
            for frame in 0..<frames {
                out[frame * 2] = left[frame]
                out[frame * 2 + 1] = right[frame]
            }
        }
        return out
    }

    public static func interleavedStereo(from sample: CMSampleBuffer) -> [Float]? {
        guard let description = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr else {
            return nil
        }
        return interleavedStereo(from: buffer)
    }
}
