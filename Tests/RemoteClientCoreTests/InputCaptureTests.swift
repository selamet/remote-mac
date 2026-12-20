import AppKit
import Testing
import RemoteKit
@testable import RemoteClientCore

@Test func normalizedMapsPictureCornersInsideLetterbox() {
    let view = CGSize(width: 1000, height: 1000), picture = PixelSize(width: 1920, height: 1080)
    let topLeft = InputCapture.normalized(CGPoint(x: 0, y: 218.75), viewSize: view, pictureSize: picture)
    let bottomRight = InputCapture.normalized(CGPoint(x: 1000, y: 781.25), viewSize: view, pictureSize: picture)
    #expect(topLeft?.x == 0); #expect(topLeft?.y == 0)
    #expect(bottomRight?.x == 65535); #expect(bottomRight?.y == 65535)
    let center = InputCapture.normalized(CGPoint(x: 500, y: 500), viewSize: view, pictureSize: picture)
    #expect(center?.x == 32768); #expect(center?.y == 32768)
}

@Test func pointInLetterboxBarIsNil() {
    let view = CGSize(width: 1000, height: 1000), picture = PixelSize(width: 1920, height: 1080)
    #expect(InputCapture.normalized(CGPoint(x: 500, y: 100), viewSize: view, pictureSize: picture) == nil)
    #expect(InputCapture.normalized(CGPoint(x: 500, y: 500), viewSize: .zero, pictureSize: picture) == nil)
}

private func keyEvent(_ type: NSEvent.EventType, code: UInt16, flags: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

@Test func keyEventBecomesKeyMessageWithCodeAndFlags() {
    let down = InputCapture.controlMessage(for: keyEvent(.keyDown, code: 8, flags: [.command]), at: (0, 0))
    #expect(down == .key(code: 8, down: true, flags: 0x10_0000))
    let up = InputCapture.controlMessage(for: keyEvent(.keyUp, code: 8, flags: []), at: (0, 0))
    #expect(up == .key(code: 8, down: false, flags: 0))
}

@Test func modifierChangeBecomesKeyDownOrUpForThatModifier() {
    let pressed = InputCapture.controlMessage(for: keyEvent(.flagsChanged, code: 56, flags: [.shift]), at: (0, 0))
    #expect(pressed == .key(code: 56, down: true, flags: 0x2_0000))
    let released = InputCapture.controlMessage(for: keyEvent(.flagsChanged, code: 56, flags: []), at: (0, 0))
    #expect(released == .key(code: 56, down: false, flags: 0))
}

@Test func mouseButtonBecomesButtonMessageAtNormalizedPoint() throws {
    let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
    #expect(InputCapture.controlMessage(for: event, at: (100, 200)) == .button(index: 1, down: true, x: 100, y: 200, clicks: 2))
    #expect(InputCapture.inputEvent(for: event, at: (100, 200)) == nil)
}

@Test func mouseMoveBecomesPointerEvent() throws {
    let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    #expect(InputCapture.inputEvent(for: event, at: (7, 9)) == .pointer(x: 7, y: 9))
    #expect(InputCapture.controlMessage(for: event, at: (7, 9)) == nil)
}

@Test func scrollEventCarriesPixelDeltasAndPhases() throws {
    let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 5, wheel2: -3, wheel3: 0))
    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)   // changed
    let event = try #require(NSEvent(cgEvent: cg))
    #expect(InputCapture.inputEvent(for: event, at: (0, 0)) == .scroll(dx: -3, dy: 5, phase: 4, momentum: 0))
}

private let box = CGSize(width: 1000, height: 1000), wide = PixelSize(width: 1920, height: 1080)

@Test func releaseAndDragOutsideThePictureAreClampedToItsEdge() {
    let up = InputCapture.point(for: .leftMouseUp, location: CGPoint(x: 500, y: 100), viewSize: box, pictureSize: wide)
    #expect(up?.x == 32768); #expect(up?.y == 0)
    let drag = InputCapture.point(for: .leftMouseDragged, location: CGPoint(x: -50, y: 2000), viewSize: box, pictureSize: wide)
    #expect(drag?.x == 0); #expect(drag?.y == 65535)
}

@Test func moveAndPressOutsideThePictureAreDropped() {
    #expect(InputCapture.point(for: .mouseMoved, location: CGPoint(x: 500, y: 100), viewSize: box, pictureSize: wide) == nil)
    #expect(InputCapture.point(for: .leftMouseDown, location: CGPoint(x: 500, y: 100), viewSize: box, pictureSize: wide) == nil)
    #expect(InputCapture.point(for: .keyDown, location: CGPoint(x: 500, y: 100), viewSize: box, pictureSize: wide) != nil)
}

@Test func heldInputReleasesEverythingStillDownOnce() {
    var held = HeldInput()
    held.note(.key(code: 55, down: true, flags: 0x10_0000))
    held.note(.key(code: 8, down: true, flags: 0x10_0000))
    held.note(.key(code: 8, down: false, flags: 0x10_0000))
    held.note(.button(index: 0, down: true, x: 10, y: 20, clicks: 1))
    held.note(.ping(clientTime: 1))
    #expect(held.releaseAll() == [.key(code: 55, down: false, flags: 0), .button(index: 0, down: false, x: 10, y: 20, clicks: 1)])
    #expect(held.releaseAll().isEmpty)
}
