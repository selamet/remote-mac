import Testing
@testable import RemoteClientCore

@Suite struct HardwareKeyTests {
    @Test(arguments: [
        (4, 0), (5, 11), (6, 8), (22, 1), (29, 6),      // a b c s z
        (30, 18), (34, 23), (35, 22), (39, 29),          // 1 5 6 0
        (40, 36), (41, 53), (42, 51), (43, 48), (44, 49), // return escape delete tab space
        (45, 27), (46, 24), (47, 33), (48, 30), (49, 42), (51, 41), (52, 39), (53, 50), (54, 43), (55, 47), (56, 44),
        (79, 124), (80, 123), (81, 125), (82, 126),      // arrows
        (58, 122), (61, 118), (69, 111),                 // F1 F4 F12
        (76, 117), (74, 115), (77, 119), (75, 116), (78, 121),
        (224, 59), (225, 56), (226, 58), (227, 55), (228, 62), (229, 60), (230, 61), (231, 54),
    ])
    func aHardwareKeyMapsToTheMacKeyInTheSamePlace(usage: Int, code: Int) {
        #expect(HardwareKey.macKeyCode(forHIDUsage: usage) == UInt16(code))
    }

    @Test func everyLetterHasAKey() {
        let codes = (4...29).compactMap { HardwareKey.macKeyCode(forHIDUsage: $0) }
        #expect(codes.count == 26)
        #expect(Set(codes).count == 26)
    }

    @Test func anUnknownKeyHasNoCode() {
        #expect(HardwareKey.macKeyCode(forHIDUsage: 0) == nil)
        #expect(HardwareKey.macKeyCode(forHIDUsage: 9999) == nil)
    }

    @Test func modifierFlagsKeepOnlyTheKeyboardModifiers() {
        // shift | command, plus an unrelated low bit that must not leak through.
        #expect(HardwareKey.flags(fromModifierFlags: 0x20000 | 0x100000 | 0x1) == 0x120000)
        #expect(HardwareKey.flags(fromModifierFlags: 0) == 0)
    }
}
