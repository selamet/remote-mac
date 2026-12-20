import Testing
@testable import RemoteClientCore

@Suite struct KeyboardAutoShowTests {
    @Test func focusOnATextFieldOpensTheKeyboard() {
        var rule = KeyboardAutoShow()
        #expect(rule.focusReported(text: true, keyboardUp: false) == .show)
    }

    @Test func leavingTheFieldClosesAKeyboardThatOpenedByItself() {
        var rule = KeyboardAutoShow()
        _ = rule.focusReported(text: true, keyboardUp: false)
        #expect(rule.focusReported(text: false, keyboardUp: true) == .hide)
    }

    @Test func aKeyboardThePersonOpenedIsLeftAlone() {
        var rule = KeyboardAutoShow()
        rule.userOpened()
        #expect(rule.focusReported(text: false, keyboardUp: true) == nil)
        #expect(rule.focusReported(text: true, keyboardUp: true) == nil)
        #expect(rule.focusReported(text: false, keyboardUp: true) == nil)
    }

    @Test func closingByHandForgetsThatItOpenedByItself() {
        var rule = KeyboardAutoShow()
        _ = rule.focusReported(text: true, keyboardUp: false)
        rule.keyboardClosed()
        #expect(rule.focusReported(text: false, keyboardUp: false) == nil)
        // The next tap on a field opens it again.
        #expect(rule.focusReported(text: true, keyboardUp: false) == .show)
    }

    @Test func nothingHappensWhenTurnedOff() {
        var rule = KeyboardAutoShow()
        rule.enabled = false
        #expect(rule.focusReported(text: true, keyboardUp: false) == nil)
    }

    @Test func turningItOffStillLetsAnAutoOpenedKeyboardStay() {
        var rule = KeyboardAutoShow()
        _ = rule.focusReported(text: true, keyboardUp: false)
        rule.enabled = false
        #expect(rule.focusReported(text: false, keyboardUp: true) == nil)
    }
}
