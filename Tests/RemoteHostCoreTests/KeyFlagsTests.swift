import Testing
@testable import RemoteHostCore

@Suite struct KeyFlagsTests {
    @Test(arguments: [123, 124, 125, 126])
    func arrowKeysCarryWhatARealKeyboardSends(code: Int) {
        // Control held: the system's desktop shortcuts match on exactly these bits.
        #expect(KeyFlags.complete(code: UInt16(code), flags: 0x40000) == 0x40000 | 0x800000 | 0x200000)
    }

    @Test(arguments: [115, 116, 117, 119, 121, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111])
    func navigationAndFunctionKeysCarryTheFnBit(code: Int) {
        #expect(KeyFlags.complete(code: UInt16(code), flags: 0) == 0x800000)
    }

    @Test func ordinaryKeysAreLeftAlone() {
        #expect(KeyFlags.complete(code: 0, flags: 0x100000) == 0x100000)
        #expect(KeyFlags.complete(code: 36, flags: 0) == 0)
        #expect(KeyFlags.complete(code: 0x3B, flags: 0x40000) == 0x40000)
    }

    @Test func flagsAlreadyThereAreNotDoubled() {
        #expect(KeyFlags.complete(code: 124, flags: 0xA40000) == 0xA40000)
    }
}
