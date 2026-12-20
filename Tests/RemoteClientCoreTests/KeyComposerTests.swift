import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore

@Suite struct KeyComposerTests {
    private let cmd: UInt32 = 0x100000, shift: UInt32 = 0x20000, opt: UInt32 = 0x80000

    @Test func plainTypingIsSentAsTextWhateverTheMacsLayoutIs() {
        var composer = KeyComposer()
        #expect(composer.type("ş") == [.text("ş")])
        #expect(composer.type("merhaba dünya") == [.text("merhaba dünya")])
    }

    @Test func returnAndTabFromTheKeyboardArePressedAsKeys() {
        var composer = KeyComposer()
        #expect(composer.type("\n") == [.key(code: 36, down: true, flags: 0), .key(code: 36, down: false, flags: 0)])
        #expect(composer.type("\t") == [.key(code: 48, down: true, flags: 0), .key(code: 48, down: false, flags: 0)])
    }

    @Test func anArmedModifierWrapsTheNextKeyAndThenLetsGo() {
        var composer = KeyComposer()
        composer.toggle(.command)
        #expect(composer.armed == [.command])
        #expect(composer.type("c") == [
            .key(code: 0x37, down: true, flags: cmd),
            .key(code: 8, down: true, flags: cmd),
            .key(code: 8, down: false, flags: cmd),
            .key(code: 0x37, down: false, flags: 0),
        ])
        #expect(composer.armed.isEmpty)
        #expect(composer.type("c") == [.text("c")])
    }

    @Test func severalModifiersGoDownInAFixedOrderAndComeUpInReverse() {
        var composer = KeyComposer()
        composer.toggle(.shift); composer.toggle(.command)
        #expect(composer.press(.left) == [
            .key(code: 0x37, down: true, flags: cmd),
            .key(code: 0x38, down: true, flags: cmd | shift),
            .key(code: 123, down: true, flags: cmd | shift),
            .key(code: 123, down: false, flags: cmd | shift),
            .key(code: 0x38, down: false, flags: cmd),
            .key(code: 0x37, down: false, flags: 0),
        ])
        #expect(composer.armed.isEmpty)
    }

    @Test func togglingAnArmedModifierAgainDisarmsIt() {
        var composer = KeyComposer()
        composer.toggle(.option); composer.toggle(.option)
        #expect(composer.armed.isEmpty)
        #expect(composer.press(.escape) == [.key(code: 53, down: true, flags: 0), .key(code: 53, down: false, flags: 0)])
    }

    @Test func anUppercaseLetterWithAModifierUsesTheSameKey() {
        var composer = KeyComposer()
        composer.toggle(.command)
        #expect(composer.type("V").contains(.key(code: 9, down: true, flags: cmd)))
    }

    @Test func aCharacterWithNoKeyIsStillTypedAndTheModifierIsReleased() {
        var composer = KeyComposer()
        composer.toggle(.option)
        #expect(composer.type("ğ") == [.text("ğ")])
        #expect(composer.armed.isEmpty)
    }

    @Test func aReadyMadeShortcutIgnoresWhatIsArmedAndLeavesItAlone() {
        var composer = KeyComposer()
        composer.toggle(.shift)
        #expect(composer.shortcut([.command], .tab) == [
            .key(code: 0x37, down: true, flags: cmd),
            .key(code: 48, down: true, flags: cmd),
            .key(code: 48, down: false, flags: cmd),
            .key(code: 0x37, down: false, flags: 0),
        ])
        #expect(composer.armed == [.shift])
    }

    @Test func textMessageRoundTrips() throws {
        let message = ControlMessage.text("çğıöşü İ 😀")
        #expect(try ControlMessage(decoding: message.encoded()) == message)
    }
}
