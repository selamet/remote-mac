import AVFoundation
import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct AudioStreamTests {
    private func tone(frames: Int) -> [Float] {
        (0..<frames).flatMap { i -> [Float] in
            let v = Float(sin(Double(i) * 2 * .pi * 440 / 48_000)) * 0.5
            return [v, v]
        }
    }

    private func audioPackets(_ h: SessionHarness) -> [AudioPacket] {
        var opener = h.mediaOpener!
        return h.channel.medias.compactMap { datagram in
            guard let plain = try? opener.open(datagram), let (kind, body) = try? MediaPacket.unwrap(plain), kind == .audio else { return nil }
            return try? AudioPacket(decoding: body)
        }
    }

    @Test func audioPacketRoundTrips() throws {
        let packet = AudioPacket(number: 7, captureTime: 123_456, payload: Data([1, 2, 3]))
        #expect(try AudioPacket(decoding: packet.encoded()) == packet)
        #expect(try ControlMessage(decoding: ControlMessage.audio(enabled: true).encoded()) == .audio(enabled: true))
    }

    @Test func soundIsSentOnceTheClientAsksForIt() async throws {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.audio(enabled: true))
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        h.source.emit(.audio(tone(frames: 4_800), captureTime: 5))
        #expect(await eventually { self.audioPackets(h).count >= 4 })
        let packets = audioPackets(h)
        #expect(packets.map(\.number) == Array(1...UInt32(packets.count)))
        let decoder = try AudioDecoder()
        // The codec holds back a little at the start; the rest comes out whole.
        let decoded = try packets.reduce(0) { $0 + (try decoder.decode($1.payload).count) }
        #expect(decoded >= 2 * 960 * (packets.count - 1))
        #expect(h.channel.medias.allSatisfy { $0.count <= 1200 })
        await h.session.connectionClosed()
    }

    @Test func noSoundIsSentUnlessAsked() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        h.source.emit(.audio(tone(frames: 4_800), captureTime: 5))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(audioPackets(h).isEmpty)
        await h.session.connectionClosed()
    }

    @Test func turningSoundOffStopsIt() async {
        let h = SessionHarness()
        await h.handshake()
        await h.send(.audio(enabled: true))
        await h.send(.configure(width: 1280, height: 720, fps: 60))
        h.source.emit(.audio(tone(frames: 1_920), captureTime: 5))
        #expect(await eventually { self.audioPackets(h).count == 2 })
        await h.send(.audio(enabled: false))
        h.source.emit(.audio(tone(frames: 1_920), captureTime: 6))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(audioPackets(h).count == 2)
        await h.session.connectionClosed()
    }
}

@Suite struct AudioSamplesTests {
    private func buffer(channels: UInt32, interleaved: Bool, frames: Int, fill: (Int, Int) -> Float) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: channels, interleaved: interleaved)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            for channel in 0..<Int(channels) {
                if interleaved { buffer.floatChannelData![0][frame * Int(channels) + channel] = fill(frame, channel) }
                else { buffer.floatChannelData![channel][frame] = fill(frame, channel) }
            }
        }
        return buffer
    }

    @Test func separateChannelsAreWovenTogether() {
        let b = buffer(channels: 2, interleaved: false, frames: 3) { frame, channel in Float(frame * 10 + channel) }
        #expect(AudioSamples.interleavedStereo(from: b) == [0, 1, 10, 11, 20, 21])
    }

    @Test func alreadyWovenSamplesPassThrough() {
        let b = buffer(channels: 2, interleaved: true, frames: 2) { frame, channel in Float(frame * 10 + channel) }
        #expect(AudioSamples.interleavedStereo(from: b) == [0, 1, 10, 11])
    }

    @Test func oneChannelPlaysOnBothSides() {
        let b = buffer(channels: 1, interleaved: false, frames: 2) { frame, _ in Float(frame + 1) }
        #expect(AudioSamples.interleavedStereo(from: b) == [1, 1, 2, 2])
    }

    @Test func soundThatIsNotFloatSamplesIsLeftOut() {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
        b.frameLength = 4
        #expect(AudioSamples.interleavedStereo(from: b) == nil)
    }
}
