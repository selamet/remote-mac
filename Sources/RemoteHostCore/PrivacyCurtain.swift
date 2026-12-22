import AppKit
import RemoteKit

/// Black windows over every screen of this Mac. They let clicks through, so remote input keeps
/// working, and the capture leaves them out, so the client still sees the desktop.
@MainActor
final class PrivacyCurtain {
    private var windows: [NSWindow] = []

    var windowIDs: [CGWindowID] { windows.map { CGWindowID($0.windowNumber) } }

    func draw() {
        lift()
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            let label = NSTextField(labelWithString: L("Remote Mac · This Mac is being used remotely"))
            label.textColor = NSColor.white.withAlphaComponent(0.35)
            label.font = .systemFont(ofSize: 15, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            if let content = window.contentView {
                content.addSubview(label)
                NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                                             label.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -48)])
            }
            window.orderFrontRegardless()
            windows.append(window)
        }
    }

    func lift() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}
