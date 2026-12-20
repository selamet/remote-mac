import Foundation

/// Translates keys of a keyboard attached to a phone or tablet, which report USB HID usages,
/// into the Mac's virtual key codes. Keys map by position, like a keyboard plugged into the Mac.
public enum HardwareKey {
    public static func macKeyCode(forHIDUsage usage: Int) -> UInt16? { table[usage] }

    /// `UIKeyModifierFlags` uses the same bits as `CGEventFlags` for caps lock, shift, control,
    /// option and command; everything else is dropped.
    public static func flags(fromModifierFlags raw: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: raw) & 0x1F0000
    }

    private static let table: [Int: UInt16] = {
        var map: [Int: UInt16] = [:]
        // a…z
        let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        for (index, code) in letters.enumerated() { map[4 + index] = code }
        // 1…9, 0
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
        for (index, code) in digits.enumerated() { map[30 + index] = code }
        // F1…F12
        let functions: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        for (index, code) in functions.enumerated() { map[58 + index] = code }
        let others: [Int: UInt16] = [
            40: 36, 41: 53, 42: 51, 43: 48, 44: 49, 45: 27, 46: 24, 47: 33, 48: 30, 49: 42, 51: 41, 52: 39, 53: 50,
            54: 43, 55: 47, 56: 44, 57: 57, 74: 115, 75: 116, 76: 117, 77: 119, 78: 121, 79: 124, 80: 123, 81: 125,
            82: 126, 100: 10, 224: 59, 225: 56, 226: 58, 227: 55, 228: 62, 229: 60, 230: 61, 231: 54,
        ]
        map.merge(others) { _, new in new }
        return map
    }()
}
