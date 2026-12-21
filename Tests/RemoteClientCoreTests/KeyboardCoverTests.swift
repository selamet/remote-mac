import CoreGraphics
import Testing
@testable import RemoteClientCore

private let view = CGRect(x: 0, y: 0, width: 1194, height: 834)

@Test func aDockedKeyboardCoversFromItsTopToTheBottomOfTheView() {
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 434, width: 1194, height: 400), in: view) == 400)
}

@Test func aKeyboardOffTheBottomOfTheScreenCoversNothing() {
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 834, width: 1194, height: 400), in: view) == 0)
    #expect(KeyboardCover.height(keyboard: .zero, in: view) == 0)
}

@Test func aMinimisedKeyboardIsOnlyAStripAndCoversNothing() {
    // What iPad reports once the keyboard is shrunk to its small bar.
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 779, width: 1194, height: 55), in: view) == 0)
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 800, width: 1194, height: 34), in: view) == 0)
}

@Test func aFloatingKeyboardCoversNothing() {
    #expect(KeyboardCover.height(keyboard: CGRect(x: 400, y: 400, width: 320, height: 290), in: view) == 0)
}

@Test func aPhoneKeyboardInLandscapeStillCounts() {
    let phone = CGRect(x: 0, y: 0, width: 932, height: 430)
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 230, width: 932, height: 200), in: phone) == 200)
}

@Test func onlyThePartOverTheViewCounts() {
    // The app's window is shorter than the screen: the keyboard reaches 100 points below it.
    #expect(KeyboardCover.height(keyboard: CGRect(x: 0, y: 534, width: 1194, height: 400), in: view) == 300)
}
