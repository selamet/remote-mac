import AVFoundation
import Foundation

public enum AudioCodecError: Error { case unavailable, badPacket }

/// The one sound format on the wire: Opus, 48 kHz stereo, 20 ms packets.
public enum AudioFormat {
    public static let sampleRate = 48_000.0
    public static let channels = 2
    /// Samples per channel in one packet.
    public static let packetFrames = 960
    public static let bitRate = 96_000

    static let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: true)!
    static let opus: AVAudioFormat? = {
        var description = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                                      mBytesPerPacket: 0, mFramesPerPacket: UInt32(packetFrames), mBytesPerFrame: 0,
                                                      mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &description)
    }()
}

/// Turns interleaved stereo samples into Opus packets. Feed it pieces of any length.
public final class AudioEncoder {
    private let converter: AVAudioConverter
    private var pending: [Float] = []

    public init() throws {
        guard let opus = AudioFormat.opus, let converter = AVAudioConverter(from: AudioFormat.pcm, to: opus) else {
            throw AudioCodecError.unavailable
        }
        converter.bitRate = AudioFormat.bitRate
        self.converter = converter
    }

    public func encode(interleaved samples: [Float]) -> [Data] {
        pending += samples
        let perPacket = AudioFormat.packetFrames * AudioFormat.channels
        var packets: [Data] = []
        while pending.count >= perPacket {
            let chunk = Array(pending.prefix(perPacket))
            pending.removeFirst(perPacket)
            if let packet = encodePacket(chunk) { packets.append(packet) }
        }
        return packets
    }

    private func encodePacket(_ chunk: [Float]) -> Data? {
        guard let input = AVAudioPCMBuffer(pcmFormat: AudioFormat.pcm, frameCapacity: AVAudioFrameCount(AudioFormat.packetFrames)) else { return nil }
        input.frameLength = AVAudioFrameCount(AudioFormat.packetFrames)
        chunk.withUnsafeBufferPointer { source in
            input.floatChannelData![0].update(from: source.baseAddress!, count: chunk.count)
        }
        let output = AVAudioCompressedBuffer(format: converter.outputFormat, packetCapacity: 1, maximumPacketSize: 1_500)
        var given = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if given { outStatus.pointee = .noDataNow; return nil }
            given = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, output.packetCount > 0, output.byteLength > 0 else { return nil }
        return Data(bytes: output.data, count: Int(output.byteLength))
    }
}

/// Turns Opus packets back into interleaved stereo samples.
public final class AudioDecoder {
    private let converter: AVAudioConverter
    private let opus: AVAudioFormat

    public init() throws {
        guard let opus = AudioFormat.opus, let converter = AVAudioConverter(from: opus, to: AudioFormat.pcm) else {
            throw AudioCodecError.unavailable
        }
        self.opus = opus
        self.converter = converter
    }

    public func decode(_ packet: Data) throws -> [Float] {
        guard !packet.isEmpty, packet.count <= 1_500 else { throw AudioCodecError.badPacket }
        let input = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.withUnsafeBytes { input.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count) }
        input.byteLength = UInt32(packet.count)
        input.packetCount = 1
        input.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        guard let output = AVAudioPCMBuffer(pcmFormat: AudioFormat.pcm, frameCapacity: AVAudioFrameCount(AudioFormat.packetFrames * 2)) else {
            throw AudioCodecError.badPacket
        }
        var given = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if given { outStatus.pointee = .noDataNow; return nil }
            given = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, error == nil else { throw AudioCodecError.badPacket }
        let count = Int(output.frameLength) * AudioFormat.channels
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: count))
    }
}
