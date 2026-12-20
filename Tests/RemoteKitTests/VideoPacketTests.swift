import Foundation
import Testing
@testable import RemoteKit

func testFrame(_ n: UInt32, key: Bool, size: Int = 3000) -> EncodedFrame {
    EncodedFrame(number: n, isKeyframe: key, captureTime: UInt64(n),
                 data: Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &+ Int(n)) }))
}

@Test func splitsAndReassemblesInOrder() {
    let f = testFrame(1, key: true); let ps = Packetizer.packets(for: f, maxPayload: 1000)
    #expect(ps.count == 3); #expect(ps.allSatisfy { $0.payload.count <= 1000 })
    var r = Reassembler(); #expect(ps.flatMap { r.ingest($0) } == [.frame(f)])
}

@Test func toleratesReorderAndDuplicates() {
    let f = testFrame(1, key: true); var ps = Packetizer.packets(for: f, maxPayload: 1000); ps.swapAt(0, 2); ps.append(ps[1])
    var r = Reassembler(); #expect(ps.flatMap { r.ingest($0) } == [.frame(f)])
}

@Test func lostPacketAsksForKeyframeOnceThenRecovers() {
    var r = Reassembler(); var out: [Reassembler.Output] = []
    for p in Packetizer.packets(for: testFrame(1, key: true), maxPayload: 1000) { out += r.ingest(p) }
    for p in Packetizer.packets(for: testFrame(2, key: false), maxPayload: 1000).dropLast() { out += r.ingest(p) }
    for n in UInt32(3)...4 { for p in Packetizer.packets(for: testFrame(n, key: false), maxPayload: 1000) { out += r.ingest(p) } }
    let k = testFrame(5, key: true); for p in Packetizer.packets(for: k, maxPayload: 1000) { out += r.ingest(p) }
    #expect(out == [.frame(testFrame(1, key: true)), .needKeyframe, .frame(k)])
}

@Test func packetHeaderRoundTrips() throws {
    let p = Packetizer.packets(for: testFrame(7, key: true), maxPayload: 500)[1]
    #expect(p.encoded().count == VideoPacket.headerSize + p.payload.count)
    #expect(try VideoPacket(decoding: p.encoded()) == p)
}

@Test func emptyFrameProducesNoPackets() {
    #expect(Packetizer.packets(for: testFrame(1, key: true, size: 0), maxPayload: 1000).isEmpty)
}

@Test func lateDuplicateOfDeliveredFrameIsIgnored() {
    let f = testFrame(1, key: true); let ps = Packetizer.packets(for: f, maxPayload: 1000)
    var r = Reassembler(); for p in ps { _ = r.ingest(p) }
    #expect(ps.flatMap { r.ingest($0) }.isEmpty)
}

@Test func packetWithInconsistentIndexIsIgnored() {
    var r = Reassembler()
    let bad = VideoPacket(frame: 1, index: 9, count: 2, isKeyframe: true, captureTime: 0, payload: Data([1]))
    #expect(r.ingest(bad).isEmpty)
    let zero = VideoPacket(frame: 1, index: 0, count: 0, isKeyframe: true, captureTime: 0, payload: Data())
    #expect(r.ingest(zero).isEmpty)
}

@Test func lostKeyframeIsRequestedAgain() {
    var r = Reassembler(); var out: [Reassembler.Output] = []
    for p in Packetizer.packets(for: testFrame(1, key: true), maxPayload: 1000).dropLast() { out += r.ingest(p) }
    for n in UInt32(2)...70 { for p in Packetizer.packets(for: testFrame(n, key: false), maxPayload: 1000) { out += r.ingest(p) } }
    #expect(out.filter { $0 == .needKeyframe }.count == 3)
    #expect(!out.contains { if case .frame = $0 { return true } else { return false } })
}

@Test func packetOvertakingAcrossFrameBoundaryStillDeliversBothFrames() {
    let a = testFrame(1, key: true), b = testFrame(2, key: false)
    let pa = Packetizer.packets(for: a, maxPayload: 1000), pb = Packetizer.packets(for: b, maxPayload: 1000)
    var r = Reassembler(); var out: [Reassembler.Output] = []
    for p in [pa[0], pa[1], pb[0], pa[2], pb[1], pb[2]] { out += r.ingest(p) }
    #expect(out == [.frame(a), .frame(b)])
}

@Test func completeKeyframeSkipsPastAnIncompleteOlderFrame() {
    var r = Reassembler(); var out: [Reassembler.Output] = []
    for p in Packetizer.packets(for: testFrame(1, key: true), maxPayload: 1000) { out += r.ingest(p) }
    for p in Packetizer.packets(for: testFrame(2, key: false), maxPayload: 1000).dropLast() { out += r.ingest(p) }
    let k = testFrame(3, key: true); for p in Packetizer.packets(for: k, maxPayload: 1000) { out += r.ingest(p) }
    #expect(out == [.frame(testFrame(1, key: true)), .frame(k)])
}
