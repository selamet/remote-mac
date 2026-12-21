import AppKit
import RemoteKit

/// What is open on this Mac, and a way to bring one of them forward.
public protocol AppLister: Sendable {
    func list() -> [AppInfo]
    func activate(pid: UInt32)
}

/// The apps that show in the Dock, in the order they were launched.
public final class WorkspaceAppLister: AppLister {
    public init() {}

    public func list() -> [AppInfo] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .prefix(60)
            .map { app in
                AppInfo(pid: UInt32(clamping: app.processIdentifier), name: app.localizedName ?? L("Uygulama"),
                        icon: app.icon.flatMap { Self.png($0, side: 96) } ?? Data(), isActive: app.isActive)
            }
    }

    /// Bringing a full-screen app forward also takes the Mac to that app's own space.
    public func activate(pid: UInt32) {
        NSRunningApplication(processIdentifier: pid_t(clamping: pid))?.activate(options: [.activateAllWindows])
    }

    private static func png(_ image: NSImage, side: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
