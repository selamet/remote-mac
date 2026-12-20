import AppKit
import ApplicationServices

/// Answers whether the thing that has keyboard focus on this Mac is a place to type.
public protocol FocusProbe: Sendable {
    func textFieldFocused() -> Bool
}

/// Asks the Accessibility API, which the app already needs for input. Apps that draw their own
/// interface and do not describe it to Accessibility simply answer no.
public final class AccessibilityFocusProbe: FocusProbe, @unchecked Sendable {
    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String, "AXSearchField",
    ]

    private let system = AXUIElementCreateSystemWide()
    private let lock = NSLock()
    private var prepared: Set<pid_t> = []

    public init() {
        // A busy app must not hold the session up.
        AXUIElementSetMessagingTimeout(system, 0.25)
    }

    public func textFieldFocused() -> Bool {
        prepareFrontmostApp()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let element = value as! AXUIElement
        if let role = string(element, kAXRoleAttribute), Self.textRoles.contains(role) { return true }
        if let subrole = string(element, kAXSubroleAttribute), Self.textRoles.contains(subrole) { return true }
        // Editors that use their own roles still expose an insertion point that can be moved.
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success
            && settable.boolValue
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Electron apps describe their contents only when asked to; ask once per app. Other apps
    /// ignore the request.
    private func prepareFrontmostApp() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        lock.lock()
        let isNew = prepared.insert(pid).inserted
        if prepared.count > 64 { prepared = [pid] }
        lock.unlock()
        guard isNew else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
