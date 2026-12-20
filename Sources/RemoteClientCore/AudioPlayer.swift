import AVFoundation
import Foundation
import RemoteKit

/// Plays the Mac's sound as it arrives. Late sound is dropped rather than queued: staying in step
/// with the picture matters more than playing every packet.
public final class AudioPlayer: @unchecked Sendable {
    /// Packets waiting to be played beyond which new ones are dropped (20 ms each).
    static let backlogLimit = 8

    private let queue = DispatchQueue(label: "remotemac.audio.play")
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: AudioFormat.sampleRate, channels: AVAudioChannelCount(AudioFormat.channels))!
    private var decoder: AudioDecoder?
    private var running = false
    private var waiting = 0

    public init() {}

    public func play(_ packet: AudioPacket) {
        queue.async {
            guard self.waiting < Self.backlogLimit, self.start() else { return }
            guard let samples = try? self.decoder?.decode(packet.payload), !samples.isEmpty,
                  let buffer = self.buffer(from: samples) else { return }
            self.waiting += 1
            self.node.scheduleBuffer(buffer) { [weak self] in
                self?.queue.async { self?.waiting -= 1 }
            }
        }
    }

    public func stop() {
        queue.async {
            guard self.running else { return }
            self.running = false
            self.node.stop()
            self.engine.stop()
            self.decoder = nil
            self.waiting = 0
        }
    }

    private func start() -> Bool {
        if running { return true }
        guard let decoder = try? AudioDecoder() else { return false }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if node.engine == nil {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        do { try engine.start() } catch { return false }
        node.play()
        self.decoder = decoder
        running = true
        return true
    }

    private func buffer(from interleaved: [Float]) -> AVAudioPCMBuffer? {
        let frames = interleaved.count / AudioFormat.channels
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            channels[0][frame] = interleaved[frame * 2]
            channels[1][frame] = interleaved[frame * 2 + 1]
        }
        return buffer
    }
}
