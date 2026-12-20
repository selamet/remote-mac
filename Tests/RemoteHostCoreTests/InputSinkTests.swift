import CoreGraphics
import Foundation
import Testing
@testable import RemoteHostCore

/// Records every call so tests can assert on what reached the sink.
final class RecordingSink: InputSink, @unchecked Sendable {
    enum Call: Equatable {
        case key(UInt16, Bool, UInt32), button(UInt8, Bool, CGPoint, UInt8), pointer(CGPoint), scroll(Int16, Int16, UInt8, UInt8), text(String), apps
    }
    private let lock = NSLock(); private var recorded: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return recorded }
    private func add(_ c: Call) { lock.lock(); recorded.append(c); lock.unlock() }
    func key(code: UInt16, down: Bool, flags: UInt32) { add(.key(code, down, flags)) }
    func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8) { add(.button(index, down, point, clicks)) }
    func pointer(to point: CGPoint) { add(.pointer(point)) }
    func text(_ string: String) { add(.text(string)) }
    func openApps() { add(.apps) }
    func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) { add(.scroll(dx, dy, phase, momentum)) }
}

@Test func mapsCornersAndCenter() {
    let b = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    #expect(PointerMapper.point(x: 0, y: 0, displayBounds: b) == CGPoint(x: 0, y: 0))
    #expect(PointerMapper.point(x: 65535, y: 65535, displayBounds: b) == CGPoint(x: 1919, y: 1079))
    let c = PointerMapper.point(x: 32768, y: 32768, displayBounds: b)
    #expect(abs(c.x - 960) <= 1); #expect(abs(c.y - 540) <= 1)
}

@Test func mapsIntoOffsetDisplay() {
    let b = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    #expect(PointerMapper.point(x: 0, y: 0, displayBounds: b) == CGPoint(x: -1920, y: 0))
    #expect(PointerMapper.point(x: 65535, y: 65535, displayBounds: b) == CGPoint(x: -1, y: 1079))
}

@Test func trackerReportsHeldKeysOnce() {
    var t = PressedKeyTracker()
    t.key(code: 56, down: true); t.key(code: 0, down: true); t.key(code: 0, down: false); t.button(index: 1, down: true)
    let held = t.releaseAll()
    #expect(held.keys == [56]); #expect(held.buttons == [1])
    let again = t.releaseAll()
    #expect(again.keys.isEmpty); #expect(again.buttons.isEmpty)
}

@Test func releaseAllSendsKeyUpForEverythingHeld() {
    let recorder = RecordingSink(); let sink = TrackingInputSink(wrapping: recorder)
    sink.key(code: 55, down: true, flags: 0x10_0000); sink.key(code: 8, down: true, flags: 0x10_0000)
    sink.button(index: 0, down: true, at: CGPoint(x: 5, y: 5), clicks: 1)
    sink.releaseAll(at: CGPoint(x: 7, y: 9))
    #expect(recorder.calls.suffix(3) == [.key(8, false, 0), .key(55, false, 0), .button(0, false, CGPoint(x: 7, y: 9), 1)])
    sink.releaseAll(at: .zero)
    #expect(recorder.calls.count == 6)
}

@Test func trackingSinkForwardsEverything() {
    let recorder = RecordingSink(); let sink = TrackingInputSink(wrapping: recorder)
    sink.pointer(to: CGPoint(x: 1, y: 2)); sink.scroll(dx: 3, dy: -4, phase: 1, momentum: 0)
    #expect(recorder.calls == [.pointer(CGPoint(x: 1, y: 2)), .scroll(3, -4, 1, 0)])
}
