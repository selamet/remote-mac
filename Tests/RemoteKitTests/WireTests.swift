import Foundation
import Testing
@testable import RemoteKit

@Test func roundTripsIntegersBigEndian() throws {
    var w = ByteWriter(); w.u8(0xAB); w.u16(0x0102); w.u32(0x0A0B0C0D); w.u64(1 << 40)
    #expect(w.data.prefix(3) == Data([0xAB, 0x01, 0x02]))
    var r = ByteReader(w.data)
    #expect(try r.u8() == 0xAB); #expect(try r.u16() == 0x0102)
    #expect(try r.u32() == 0x0A0B0C0D); #expect(try r.u64() == 1 << 40); #expect(r.remaining == 0)
}

@Test func readingPastEndThrowsTruncated() {
    var r = ByteReader(Data([1])); #expect(throws: WireError.truncated) { try r.u16() }
}

@Test func lengthPrefixedRoundTrips() throws {
    var w = ByteWriter(); w.lengthPrefixed(Data("hi".utf8)); var r = ByteReader(w.data)
    #expect(try r.lengthPrefixed() == Data("hi".utf8))
}
