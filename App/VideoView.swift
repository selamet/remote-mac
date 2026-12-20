import AVFoundation
import RemoteClientCore
import RemoteKit
import SwiftUI
import UIKit

/// Shows the stream and turns touches into pointer input: a finger on the glass is the mouse
/// with its button held, so a tap clicks and a drag drags. Two fingers scroll.
final class VideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    private var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    var pictureSize = PixelSize(width: 0, height: 0)
    var onPixelSizeChange: ((PixelSize) -> Void)?
    var onControl: ((ControlMessage) -> Void)?
    var onInput: ((InputEvent) -> Void)?
    var onNeedsKeyframe: (() -> Void)?
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onKeyboardChange: ((Bool) -> Void)?

    private var lastReported = PixelSize(width: 0, height: 0)
    private var pressed: (x: UInt16, y: UInt16)?
    private var lastScrollPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resizeAspect
        backgroundColor = .black
        isMultipleTouchEnabled = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        addGestureRecognizer(pan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func enqueue(_ sample: CMSampleBuffer) {
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed {
            renderer.flush()
            onNeedsKeyframe?()
        }
        renderer.enqueue(sample)
    }

    func flush() { displayLayer.sampleBufferRenderer.flush() }

    var pixelSize: PixelSize {
        let scale = window?.screen.nativeScale ?? UIScreen.main.nativeScale
        return PixelSize(width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = pixelSize
        guard window != nil, size.width > 0, size.height > 0, size != lastReported else { return }
        lastReported = size
        onPixelSizeChange?(size)
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { true }

    var keyboardShown: Bool { isFirstResponder }

    func setKeyboard(shown: Bool) {
        if shown { becomeFirstResponder() } else { resignFirstResponder() }
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onKeyboardChange?(true) }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onKeyboardChange?(false) }
        return resigned
    }

    // What is typed goes to the Mac untouched; corrections belong to the app in front there.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark

    // MARK: Touch as pointer

    private func point(_ touch: UITouch, clamp: Bool) -> (x: UInt16, y: UInt16)? {
        let location = touch.location(in: self)
        return clamp ? InputCapture.clamped(location, viewSize: bounds.size, pictureSize: pictureSize)
                     : InputCapture.normalized(location, viewSize: bounds.size, pictureSize: pictureSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard pressed == nil, event?.allTouches?.count == 1, let touch = touches.first, let n = point(touch, clamp: false) else { return }
        pressed = n
        onInput?(.pointer(x: n.x, y: n.y))
        onControl?(.button(index: 0, down: true, x: n.x, y: n.y, clicks: UInt8(clamping: max(touch.tapCount, 1))))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard pressed != nil, let touch = touches.first, let n = point(touch, clamp: true) else { return }
        pressed = n
        onInput?(.pointer(x: n.x, y: n.y))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches.first) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches.first) }

    /// The button always comes back up, wherever the finger left the glass.
    private func release(_ touch: UITouch?) {
        guard let held = pressed else { return }
        let n = touch.flatMap { point($0, clamp: true) } ?? held
        pressed = nil
        onControl?(.button(index: 0, down: false, x: n.x, y: n.y, clicks: UInt8(clamping: max(touch?.tapCount ?? 1, 1))))
    }

    @objc private func scroll(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        let phase: UInt8
        switch pan.state {
        case .began: phase = 1
        case .changed: phase = 4
        case .ended: phase = 8
        default: phase = 16
        }
        onInput?(.scroll(dx: Int16(clamping: Int(translation.x.rounded())), dy: Int16(clamping: Int(translation.y.rounded())),
                         phase: phase, momentum: 0))
    }
}

extension VideoView: UIKeyInput {
    // Always true so the delete key keeps working: the text lives on the Mac, not here.
    var hasText: Bool { true }
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onDelete?() }
}

struct VideoSurface: UIViewRepresentable {
    let view: VideoView
    func makeUIView(context: Context) -> VideoView { view }
    func updateUIView(_ uiView: VideoView, context: Context) {}
}
