import AppKit
import ApplicationServices
import RemoteClientCore
import RemoteKit

/// Catches key events before the system acts on them, so shortcuts such as Command-Tab and
/// Command-Space go to the other Mac while the session window has focus. Needs the
/// Accessibility permission; without it those shortcuts simply stay local.
final class SystemShortcutTap {
    var onKey: ((ControlMessage) -> Void)?
    var isActive: (() -> Bool)?
    private var port: CFMachPort?

    var isInstalled: Bool { port != nil }

    func installIfPermitted() {
        guard port == nil, AXIsProcessTrusted() else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<SystemShortcutTap>.fromOpaque(refcon).takeUnretainedValue()
            return tap.handle(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(mask), callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard isActive?() == true, let nsEvent = NSEvent(cgEvent: event),
              let message = InputCapture.controlMessage(for: nsEvent, at: (0, 0)) else {
            return Unmanaged.passUnretained(event)
        }
        onKey?(message)
        return nil   // swallowed: the local system never sees it
    }
}
