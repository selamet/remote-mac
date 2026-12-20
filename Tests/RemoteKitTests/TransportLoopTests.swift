import Foundation
import Testing
@testable import RemoteKit

private struct LoopResult {
    var sent: [UInt32: EncodedFrame] = [:]
    var delivered: [EncodedFrame] = []
    var keyframeRequests = 0
    var largestSealed = 0
}

/// Runs frames through packetize -> wrap -> seal -> link -> open -> unwrap -> reassemble.
private func runLoop(frames: Int, lossPercent: Int, reorderWindow: Int) throws -> LoopResult {
    let shared = try SharedKey(raw: Data(repeating: 3, count: 32))
    let keys = SessionKeys(shared: shared, clientNonce: Data(count: 32), hostNonce: Data(repeating: 1, count: 32))
    var sealer = keys.sealer(.hostToClient), opener = keys.opener(.hostToClient)
    var link = SimulatedLink(lossPercent: lossPercent, reorderWindow: reorderWindow, seed: 42)
    var reassembler = Reassembler()
    var result = LoopResult()
    var nextIsKey = true
    let maxPayload = 1200 - sealOverhead - 1 - VideoPacket.headerSize

    func receive(_ datagrams: [Data]) throws {
        for datagram in datagrams {
            guard let plain = try? opener.open(datagram) else { continue }
            let (kind, body) = try MediaPacket.unwrap(plain)
            #expect(kind == .video)
            for output in reassembler.ingest(try VideoPacket(decoding: body)) {
                switch output {
                case .frame(let f): result.delivered.append(f)
                case .needKeyframe: result.keyframeRequests += 1; nextIsKey = true
                }
            }
        }
    }

    for n in 1...frames {
        let frame = EncodedFrame(number: UInt32(n), isKeyframe: nextIsKey, captureTime: UInt64(n),
                                 data: Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ n) }))
        nextIsKey = false
        result.sent[frame.number] = frame
        for packet in Packetizer.packets(for: frame, maxPayload: maxPayload) {
            let sealed = sealer.seal(MediaPacket.wrap(.video, packet.encoded()))
            result.largestSealed = max(result.largestSealed, sealed.count)
            link.send(sealed)
        }
        try receive(link.drain())
    }
    try receive(link.flush())
    return result
}

@Test func lossyLinkRecoversThroughKeyframeRequests() throws {
    let r = try runLoop(frames: 300, lossPercent: 5, reorderWindow: 3)
    #expect(r.largestSealed <= 1200)
    #expect(r.delivered.allSatisfy { r.sent[$0.number] == $0 })
    // About one frame in five loses a packet here and each loss costs a few frames until the
    // requested keyframe arrives; without retransmission (a later phase) a quarter is the floor we hold.
    #expect(r.delivered.count > 75)
    #expect(r.delivered.contains { $0.number > 280 })
    #expect(r.keyframeRequests > 0)
}

@Test func lightLossKeepsMostFrames() throws {
    let r = try runLoop(frames: 300, lossPercent: 1, reorderWindow: 1)
    #expect(r.delivered.allSatisfy { r.sent[$0.number] == $0 })
    #expect(r.delivered.count > 200)
}

@Test func cleanLinkDeliversEveryFrame() throws {
    let r = try runLoop(frames: 300, lossPercent: 0, reorderWindow: 0)
    #expect(r.delivered.map(\.number) == Array(1...300))
    #expect(r.keyframeRequests == 0)
}

@Test func simulatedLinkIsDeterministicForASeed() {
    func run() -> [Data] {
        var link = SimulatedLink(lossPercent: 30, reorderWindow: 4, seed: 7)
        var out: [Data] = []
        for i in 0..<200 { link.send(Data([UInt8(i)])); out += link.drain() }
        return out + link.flush()
    }
    let a = run()
    #expect(a == run()); #expect(a.count < 200); #expect(a.count > 100)
    #expect(a != a.sorted { $0[0] < $1[0] })
}
