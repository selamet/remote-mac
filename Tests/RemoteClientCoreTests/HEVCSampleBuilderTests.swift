import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore

@Test func builderReturnsNilBeforeFirstKeyframe() throws {
    var b = HEVCSampleBuilder()
    let delta = EncodedFrame(number: 1, isKeyframe: false, captureTime: 0, data: Data([0, 0, 0, 1, 0x02, 0x01, 0xAA]))
    #expect(try b.sampleBuffer(for: delta) == nil)
}

@Test func splitsAnnexBIntoNALUnits() {
    let data = Data([0, 0, 0, 1, 0x40, 1, 0, 0, 0, 1, 0x42, 2, 3, 0, 0, 1, 0x44])
    #expect(HEVCSampleBuilder.nalUnits(in: data) == [Data([0x40, 1]), Data([0x42, 2, 3]), Data([0x44])])
    #expect(HEVCSampleBuilder.nalUnits(in: Data([1, 2, 3])).isEmpty)
}

@Test func byeReasonsHaveTurkishMessages() {
    #expect(ClientTransport.message(for: .busy) == "Another device is connected")
    #expect(ClientTransport.message(for: .captureStopped) == "The Mac's screen stopped")
    #expect(ClientTransport.message(for: .authFailed) == "Wrong key")
    #expect(ClientTransport.message(for: .protocolError) == "Versions don't match")
}
