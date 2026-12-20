#if canImport(AppKit)
import AppKit
import AVFoundation
import RemoteKit

/// Shows the stream and reports the keyboard and mouse events that happen over it.
public final class VideoDisplayView: NSView {
    private let displayLayer = AVSampleBufferDisplayLayer()
    private var trackingArea: NSTrackingArea?
    private var lastReportedSize = PixelSize(width: 0, height: 0)

    /// The size of the picture being shown; pointer positions are mapped against it.
    public var pictureSize = PixelSize(width: 0, height: 0)
    public var onDrawableSizeChange: ((PixelSize) -> Void)?
    public var onControl: ((ControlMessage) -> Void)?
    public var onInput: ((InputEvent) -> Void)?
    /// The decoder gave up on the stream; a fresh keyframe is needed.
    public var onNeedsKeyframe: (() -> Void)?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        layer = displayLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public func enqueue(_ sample: CMSampleBuffer) {
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed {
            renderer.flush()
            onNeedsKeyframe?()
        }
        renderer.enqueue(sample)
    }

    public func flush() {
        displayLayer.sampleBufferRenderer.flush()
    }

    public var drawablePixelSize: PixelSize {
        let size = convertToBacking(bounds).size
        return PixelSize(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    public override func layout() {
        super.layout()
        reportSizeIfChanged()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        reportSizeIfChanged()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.makeFirstResponder(self)
        reportSizeIfChanged()
    }

    private func reportSizeIfChanged() {
        let size = drawablePixelSize
        guard window != nil, size.width > 0, size.height > 0, size != lastReportedSize else { return }
        lastReportedSize = size
        onDrawableSizeChange?(size)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    private func forward(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let n = InputCapture.point(for: event.type, location: point, viewSize: bounds.size, pictureSize: pictureSize) else { return }
        if let message = InputCapture.controlMessage(for: event, at: n) {
            onControl?(message)
        } else if let input = InputCapture.inputEvent(for: event, at: n) {
            onInput?(input)
        }
    }

    public override func keyDown(with event: NSEvent) { forward(event) }
    public override func keyUp(with event: NSEvent) { forward(event) }
    public override func flagsChanged(with event: NSEvent) { forward(event) }
    public override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); forward(event) }
    public override func mouseUp(with event: NSEvent) { forward(event) }
    public override func rightMouseDown(with event: NSEvent) { forward(event) }
    public override func rightMouseUp(with event: NSEvent) { forward(event) }
    public override func otherMouseDown(with event: NSEvent) { forward(event) }
    public override func otherMouseUp(with event: NSEvent) { forward(event) }
    public override func mouseMoved(with event: NSEvent) { forward(event) }
    public override func mouseDragged(with event: NSEvent) { forward(event) }
    public override func rightMouseDragged(with event: NSEvent) { forward(event) }
    public override func otherMouseDragged(with event: NSEvent) { forward(event) }
    public override func scrollWheel(with event: NSEvent) { forward(event) }
    /// Command shortcuts belong to the other Mac while this view has focus.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        forward(event)
        // AppKit does not deliver keyUp for a key released while Command is down, so the
        // release is sent right away; otherwise the key would stay down on the other Mac.
        if !event.isARepeat, let up = InputCapture.controlMessage(for: event, at: (0, 0)), case let .key(code, _, flags) = up {
            onControl?(.key(code: code, down: false, flags: flags))
        }
        return true
    }
}
#endif
