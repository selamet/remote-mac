import Foundation
import Testing
@testable import RemoteKit

private let nonce = Data((0..<32).map { UInt8($0) })

@Test func everyMessageRoundTrips() throws {
    let all: [ControlMessage] = [
        .hello(version: protocolVersion, clientNonce: nonce),
        .helloAck(hostNonce: nonce, proof: Data(repeating: 7, count: 32)),
        .clientProof(Data(repeating: 9, count: 32)),
        .configure(width: 2880, height: 1800, fps: 60),
        .streamInfo(width: 2880, height: 1620, displayWidth: 3840, displayHeight: 2160),
        .requestKeyframe,
        .key(code: 55, down: true, flags: 0x0010_0000),
        .button(index: 1, down: false, x: 65535, y: 0, clicks: 2),
        .ping(clientTime: 123_456_789_012),
        .pong(clientTime: 1, hostTime: UInt64.max),
        .bye(.busy),
    ]
    for m in all { #expect(try ControlMessage(decoding: m.encoded()) == m) }
}

@Test func unknownTypeIsInvalid() {
    #expect(throws: WireError.invalid("type")) { try ControlMessage(decoding: Data([0x7E])) }
}

@Test func truncatedMessageThrowsTruncated() {
    #expect(throws: WireError.truncated) { try ControlMessage(decoding: Data([0x10, 0x01])) }
}

@Test func unknownByeReasonIsInvalid() {
    #expect(throws: WireError.invalid("reason")) { try ControlMessage(decoding: Data([0x3F, 0xEE])) }
}

@Test func inputEventsRoundTrip() throws {
    let all: [InputEvent] = [.pointer(x: 0, y: 65535), .scroll(dx: -120, dy: 37, phase: 2, momentum: 1)]
    for e in all { #expect(try InputEvent(decoding: e.encoded()) == e) }
    #expect(throws: WireError.invalid("type")) { try InputEvent(decoding: Data([0x09])) }
}

@Test func approvalMessagesRoundTrip() throws {
    let messages: [ControlMessage] = [
        .identify(publicKey: Data(repeating: 4, count: 32), name: "Selamet'in iPhone'u", signature: Data(repeating: 8, count: 64)),
        .approvalPending, .welcome, .bye(.denied), .bye(.approvalExpired),
    ]
    for message in messages { #expect(try ControlMessage(decoding: message.encoded()) == message) }
}

@Test func theProtocolVersionIsTwo() { #expect(protocolVersion == 2) }
