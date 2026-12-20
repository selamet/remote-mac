import Foundation
import Testing
@testable import RemoteKit

@Suite struct AudioCodecTests {
    /// A 440 Hz tone, interleaved stereo, 48 kHz.
    private func tone(frames: Int, offset: Int = 0) -> [Float] {
        (0..<frames).flatMap { i -> [Float] in
            let v = Float(sin(Double(i + offset) * 2 * .pi * 440 / 48_000)) * 0.5
            return [v, v]
        }
    }

    @Test func soundSurvivesEncodingAndDecoding() throws {
        let encoder = try AudioEncoder(), decoder = try AudioDecoder()
        var decoded: [Float] = []
        var packets = 0
        // One second, fed in the uneven pieces a capture delivers.
        var fed = 0
        while fed < 48_000 {
            let n = min(1_024, 48_000 - fed)
            for packet in encoder.encode(interleaved: tone(frames: n, offset: fed)) {
                packets += 1
                #expect(packet.count < 1_200)
                decoded += try decoder.decode(packet)
            }
            fed += n
        }
        // 20 ms packets: about fifty a second.
        #expect((45...50).contains(packets))
        #expect(decoded.count >= 2 * 44_000)
        // Past the codec's start-up, the tone is still there at about its level.
        let tail = decoded.suffix(2 * 9_600)
        let rms = (tail.reduce(Float(0)) { $0 + $1 * $1 } / Float(tail.count)).squareRoot()
        #expect(rms > 0.2 && rms < 0.5)
    }

    @Test func silenceCostsAlmostNothing() throws {
        let encoder = try AudioEncoder()
        let packets = encoder.encode(interleaved: [Float](repeating: 0, count: 2 * 48_000))
        #expect(packets.reduce(0) { $0 + $1.count } < 12_000)
    }

    @Test func aLostPacketDoesNotStopTheSound() throws {
        let encoder = try AudioEncoder(), decoder = try AudioDecoder()
        let packets = encoder.encode(interleaved: tone(frames: 9_600))
        var decoded = 0
        for (index, packet) in packets.enumerated() where index != 3 { decoded += try decoder.decode(packet).count }
        #expect(decoded >= 2 * 960 * (packets.count - 2))
    }

    @Test func garbageIsRefusedWithoutCrashing() throws {
        let decoder = try AudioDecoder()
        #expect((try? decoder.decode(Data())) == nil)
    }
}
