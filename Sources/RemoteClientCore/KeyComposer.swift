import Foundation
import RemoteKit

/// A modifier key on a touch keyboard bar: tapped once, it applies to the next key only.
public enum KeyModifier: CaseIterable, Sendable {
    // The order keys go down in; they come back up in reverse.
    case control, option, command, shift

    var code: UInt16 {
        switch self {
        case .command: return 0x37
        case .shift: return 0x38
        case .option: return 0x3A
        case .control: return 0x3B
        }
    }

    /// The matching bit of `CGEventFlags`.
    var flag: UInt32 {
        switch self {
        case .shift: return 0x20000
        case .control: return 0x40000
        case .option: return 0x80000
        case .command: return 0x100000
        }
    }
}

/// Keys a touch keyboard does not have, or that must be pressed as keys rather than typed.
public enum SpecialKey: Sendable {
    case escape, tab, returnKey, delete, space, left, right, up, down
    /// Any other key, by its macOS virtual key code.
    case code(UInt16)

    var code: UInt16 {
        switch self {
        case .returnKey: return 36
        case .tab: return 48
        case .space: return 49
        case .delete: return 51
        case .escape: return 53
        case .left: return 123
        case .right: return 124
        case .down: return 125
        case .up: return 126
        case let .code(code): return code
        }
    }
}

/// Turns what a touch keyboard and its bar produce into messages for the Mac.
///
/// Plain typing travels as text, so it comes out right whatever keyboard layout the Mac uses.
/// Shortcuts travel as key presses, because the Mac matches those by key.
public struct KeyComposer: Sendable {
    public private(set) var armed: Set<KeyModifier> = []

    public init() {}

    public mutating func toggle(_ modifier: KeyModifier) {
        if armed.contains(modifier) { armed.remove(modifier) } else { armed.insert(modifier) }
    }

    /// Text from the system keyboard.
    public mutating func type(_ text: String) -> [ControlMessage] {
        if text == "\n" { return press(.returnKey) }
        if text == "\t" { return press(.tab) }
        guard !armed.isEmpty else { return text.isEmpty ? [] : [.text(text)] }
        if text.count == 1, let code = Self.ansiCodes[Character(text.lowercased())] { return press(.code(code)) }
        // No key to hold the modifiers against: type it anyway and let them go.
        armed.removeAll()
        return [.text(text)]
    }

    /// A key from the bar, with whatever is armed. The armed modifiers are used up.
    public mutating func press(_ key: SpecialKey) -> [ControlMessage] {
        defer { armed.removeAll() }
        return Self.chord(armed, key.code)
    }

    /// A ready-made shortcut such as Command-Tab; it does not touch what is armed.
    public func shortcut(_ modifiers: Set<KeyModifier>, _ key: SpecialKey) -> [ControlMessage] {
        Self.chord(modifiers, key.code)
    }

    private static func chord(_ modifiers: Set<KeyModifier>, _ code: UInt16) -> [ControlMessage] {
        let ordered = KeyModifier.allCases.filter(modifiers.contains)
        var flags: UInt32 = 0
        var messages: [ControlMessage] = []
        for modifier in ordered {
            flags |= modifier.flag
            messages.append(.key(code: modifier.code, down: true, flags: flags))
        }
        messages.append(.key(code: code, down: true, flags: flags))
        messages.append(.key(code: code, down: false, flags: flags))
        for modifier in ordered.reversed() {
            flags &= ~modifier.flag
            messages.append(.key(code: modifier.code, down: false, flags: flags))
        }
        return messages
    }

    /// Virtual key codes of the keys in their ANSI positions.
    static let ansiCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49,
    ]
}
