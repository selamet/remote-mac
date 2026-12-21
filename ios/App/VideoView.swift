import AVFoundation
import GameController
import UIKit.UIGestureRecognizerSubclass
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
    /// How much of the bottom a docked keyboard covers, in points; zero without one.
    var onKeyboardCoverChange: ((CGFloat) -> Void)?

    private var lastReported = PixelSize(width: 0, height: 0)
    /// Where the button is held down on the Mac, while it is.
    private var pressed: (x: UInt16, y: UInt16)?
    private var press = DirectPress()
    private var pressClicks: UInt8 = 1
    private var pressSerial = 0
    private var twoFingerPan: UIPanGestureRecognizer?
    private var intent = TwoFingerIntent()
    private var travelled: CGFloat = 0
    private var scrollSent = false
    private var zooming = false
    private var lastScrollPoint: CGPoint?

    /// Trackpad mode: the finger steers the pointer from where it is instead of jumping to the touch.
    var trackpad = false {
        didSet {
            guard trackpad != oldValue else { return }
            // Whatever the old mode was holding down is let go.
            cancelTrackpadTouch()
            release(nil)
            pinch.isEnabled = trackpad
            if !trackpad { resetZoom() }
        }
    }
    private var pointer = TrackpadPointer()
    private var gesture = TrackpadGesture()
    private var viewport = ZoomViewport()
    private var tracking = false
    private var pinchStartScale: CGFloat = 1
    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resizeAspect
        backgroundColor = .black
        isMultipleTouchEnabled = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        twoFingerPan = pan
        addGestureRecognizer(pan)
        let secondary = UITapGestureRecognizer(target: self, action: #selector(secondaryTap(_:)))
        secondary.numberOfTouchesRequired = 2
        addGestureRecognizer(secondary)
        pinch.isEnabled = false
        pinch.delegate = self
        addGestureRecognizer(pinch)
        let fourFingers = FourFingerPinchRecognizer(target: self, action: #selector(fourFingerPinched(_:)))
        fourFingers.delegate = self
        addGestureRecognizer(fourFingers)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
        // Three fingers across the screen: the Mac trackpad's desktop gestures, in either mode.
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.numberOfTouchesRequired = 3
            swipe.direction = direction
            swipe.delegate = self
            addGestureRecognizer(swipe)
        }
        // A mouse or trackpad attached to the device: moving, and scrolling with its wheel.
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        wheel.allowedScrollTypesMask = .all
        wheel.maximumNumberOfTouches = 0
        addGestureRecognizer(wheel)
        // The Mac's own pointer is in the picture; a second one on top would only confuse.
        addInteraction(UIPointerInteraction(delegate: self))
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
        // A new shape (rotation) makes the old zoom offsets meaningless.
        if viewport.scale > 1 { resetZoom() }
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

    /// True when a keyboard is attached; then the view takes key presses without the on-screen keyboard.
    static var hardwareKeyboardAttached: Bool { GCKeyboard.coalesced != nil }

    // MARK: Hardware keyboard

    private var pressedKeys: Set<UInt16> = []

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: true) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: false) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !forward(presses, down: false) { super.pressesCancelled(presses, with: event) }
    }

    /// Sends real keys as keys, by position, so shortcuts and the Mac's own layout work. Returns
    /// false for presses that are not keyboard keys, which then go the usual way.
    private func forward(_ presses: Set<UIPress>, down: Bool) -> Bool {
        var handled = false
        for press in presses {
            guard let key = press.key, let code = HardwareKey.macKeyCode(forHIDUsage: key.keyCode.rawValue) else { continue }
            handled = true
            // A release for a key that never went down here would be noise on the Mac.
            if down { pressedKeys.insert(code) } else if pressedKeys.remove(code) == nil { continue }
            onControl?(.key(code: code, down: down, flags: HardwareKey.flags(fromModifierFlags: key.modifierFlags.rawValue)))
        }
        return handled
    }

    // MARK: Mouse or trackpad attached to the device

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began || hover.state == .changed,
              let n = InputCapture.normalized(hover.location(in: self), viewSize: bounds.size, pictureSize: pictureSize) else { return }
        pointer.place(x: n.x, y: n.y)
        onInput?(.pointer(x: n.x, y: n.y))
    }

    private var mouseButton: UInt8?

    /// A click from a mouse lands where the mouse is, whatever the touch mode. Returns true when
    /// the touch was a mouse click and has been dealt with.
    private func mouseDown(_ touch: UITouch, _ event: UIEvent?) -> Bool {
        guard touch.type == .indirectPointer else { return false }
        guard let n = point(touch, clamp: false) else { return true }
        let index: UInt8 = event?.buttonMask.contains(.secondary) == true ? 1 : 0
        mouseButton = index
        pointer.place(x: n.x, y: n.y)
        onInput?(.pointer(x: n.x, y: n.y))
        onControl?(.button(index: index, down: true, x: n.x, y: n.y, clicks: UInt8(clamping: max(touch.tapCount, 1))))
        return true
    }

    private func mouseMoved(_ touch: UITouch) -> Bool {
        guard touch.type == .indirectPointer else { return false }
        guard mouseButton != nil, let n = point(touch, clamp: true) else { return true }
        pointer.place(x: n.x, y: n.y)
        onInput?(.pointer(x: n.x, y: n.y))
        return true
    }

    private func mouseUp(_ touch: UITouch?) {
        guard let index = mouseButton else { return }
        mouseButton = nil
        let n = touch.flatMap { point($0, clamp: true) } ?? pointer.normalized
        onControl?(.button(index: index, down: false, x: n.x, y: n.y, clicks: UInt8(clamping: max(touch?.tapCount ?? 1, 1))))
    }

    // MARK: Touch as pointer

    private func point(_ touch: UITouch, clamp: Bool) -> (x: UInt16, y: UInt16)? {
        let location = touch.location(in: self)
        return clamp ? InputCapture.clamped(location, viewSize: bounds.size, pictureSize: pictureSize)
                     : InputCapture.normalized(location, viewSize: bounds.size, pictureSize: pictureSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        if mouseDown(touch, event) { return }
        if trackpad {
            guard event?.allTouches?.count == 1 else { return cancelTrackpadTouch() }
            tracking = true
            gesture.began(at: touch.location(in: superview), time: touch.timestamp)
            return
        }
        // A second finger: this is a scroll or a swipe, and the first finger never clicked.
        guard event?.allTouches?.count == 1 else { return apply(press.cancelled()) }
        guard !press.isActive, point(touch, clamp: false) != nil else { return }
        pressClicks = UInt8(clamping: max(touch.tapCount, 1))
        apply(press.began(at: touch.location(in: self), time: touch.timestamp))
        // A finger that stays put becomes a press without waiting for it to move.
        pressSerial += 1
        let serial = pressSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + DirectPress.wait + 0.01) { [weak self] in
            guard let self, self.pressSerial == serial else { return }
            self.apply(self.press.held(time: ProcessInfo.processInfo.systemUptime))
        }
    }

    private func apply(_ actions: [DirectPress.Action]) {
        for action in actions {
            switch action {
            case let .down(location):
                guard let n = InputCapture.clamped(location, viewSize: bounds.size, pictureSize: pictureSize) else { continue }
                pressed = n
                pointer.place(x: n.x, y: n.y)
                onInput?(.pointer(x: n.x, y: n.y))
                onControl?(.button(index: 0, down: true, x: n.x, y: n.y, clicks: pressClicks))
            case let .move(location):
                guard pressed != nil, let n = InputCapture.clamped(location, viewSize: bounds.size, pictureSize: pictureSize) else { continue }
                pressed = n
                pointer.place(x: n.x, y: n.y)
                onInput?(.pointer(x: n.x, y: n.y))
            case let .up(location):
                guard let held = pressed else { continue }
                let n = InputCapture.clamped(location, viewSize: bounds.size, pictureSize: pictureSize) ?? held
                pressed = nil
                onControl?(.button(index: 0, down: false, x: n.x, y: n.y, clicks: pressClicks))
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        if mouseMoved(touch) { return }
        if trackpad {
            guard tracking else { return }
            perform(gesture.moved(to: touch.location(in: superview), time: touch.timestamp))
            return
        }
        guard event?.allTouches?.count == 1 else { return }
        apply(press.moved(to: touch.location(in: self), time: touch.timestamp))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        mouseUp(touches.first)
        if trackpad, tracking, let touch = touches.first {
            tracking = false
            perform(gesture.ended(time: touch.timestamp))
        }
        if !trackpad, let touch = touches.first {
            pressSerial += 1
            apply(press.ended(at: touch.location(in: self), time: touch.timestamp))
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        mouseUp(touches.first)
        cancelTrackpadTouch()
        release(nil)
    }

    /// A gesture took over: nothing stays pressed, and a press that had not gone out never does.
    private func release(_ touch: UITouch?) {
        pressSerial += 1
        apply(press.cancelled())
    }

    // MARK: Touch as trackpad

    private func cancelTrackpadTouch() {
        guard tracking else { return }
        tracking = false
        perform(gesture.cancelled())
    }

    private func perform(_ actions: [TrackpadGesture.Action]) {
        for action in actions {
            switch action {
            case let .move(dx, dy):
                let picture = InputCapture.pictureRect(viewSize: bounds.size, pictureSize: pictureSize)
                let n = pointer.move(dx: dx, dy: dy, pictureSize: picture.size, zoom: viewport.scale)
                onInput?(.pointer(x: n.x, y: n.y))
                followPointer()
            case let .click(count):
                let n = pointer.normalized
                onControl?(.button(index: 0, down: true, x: n.x, y: n.y, clicks: count))
                onControl?(.button(index: 0, down: false, x: n.x, y: n.y, clicks: count))
            case .dragBegan:
                let n = pointer.normalized
                onControl?(.button(index: 0, down: true, x: n.x, y: n.y, clicks: 1))
            case .dragEnded:
                let n = pointer.normalized
                onControl?(.button(index: 0, down: false, x: n.x, y: n.y, clicks: 1))
            }
        }
    }

    // MARK: Covered by the keyboard

    /// Height of whatever sits above the keyboard and also covers the picture (the key bar).
    var barHeight: CGFloat = 0 { didSet { if barHeight != oldValue { updateCover(animated: true) } } }
    private var keyboardOverlap: CGFloat = 0

    @objc private func keyboardMoved(_ note: Notification) {
        guard let window, let holder = superview else { return }
        if note.name == UIResponder.keyboardWillHideNotification {
            keyboardOverlap = 0
        } else if let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue {
            // The frame is in screen coordinates, and on iPad the app's window need not fill the
            // screen. Only the part of the keyboard that really lies over the picture counts.
            let screen = (note.object as? UIScreen ?? window.screen).coordinateSpace
            // A keyboard shrunk to its bar, or floating, covers nothing worth moving for.
            keyboardOverlap = KeyboardCover.height(keyboard: holder.convert(frame, from: screen), in: holder.bounds)
        }
        onKeyboardCoverChange?(keyboardOverlap)
        updateCover(animated: true)
    }

    /// The picture slides up just enough to show where the pointer is, and back when the keyboard goes.
    private func updateCover(animated: Bool) {
        viewport.setCover(keyboardOverlap + barHeight, viewSize: bounds.size)
        let picture = InputCapture.pictureRect(viewSize: bounds.size, pictureSize: pictureSize)
        // Held upright the picture is a band with room to spare: it is lifted just clear of the keyboard.
        if !viewport.seatAboveCover(pictureHeight: picture.height, viewSize: bounds.size) {
            let spot = CGPoint(x: picture.minX + pointer.x * picture.width, y: picture.minY + pointer.y * picture.height)
            viewport.keepVisible(spot, viewSize: bounds.size)
        }
        onSlideRoomChange?(viewport.cover > 0 && !seated)
        if animated { UIView.animate(withDuration: 0.25) { self.applyViewport() } } else { applyViewport() }
    }

    /// Whether there is anything to slide: true while part of the picture has to stay covered.
    var onSlideRoomChange: ((Bool) -> Void)?

    /// The whole picture is showing above the keyboard; nothing needs to move.
    private var seated: Bool {
        viewport.fits(pictureHeight: InputCapture.pictureRect(viewSize: bounds.size, pictureSize: pictureSize).height, viewSize: bounds.size)
    }

    /// Moves the picture by hand while the keyboard covers part of it.
    func slide(dy: CGFloat) {
        guard !seated else { return }
        viewport.slide(dy: dy, viewSize: bounds.size)
        applyViewport()
    }

    /// When zoomed in, the picture slides so the pointer stays on screen.
    private func followPointer() {
        guard !seated else { return }
        let picture = InputCapture.pictureRect(viewSize: bounds.size, pictureSize: pictureSize)
        let spot = CGPoint(x: picture.minX + pointer.x * picture.width, y: picture.minY + pointer.y * picture.height)
        viewport.keepVisible(spot, viewSize: bounds.size)
        applyViewport()
    }

    private func applyViewport() {
        // Scale about the centre first, then shift.
        transform = CGAffineTransform(translationX: viewport.offset.width, y: viewport.offset.height)
            .scaledBy(x: viewport.scale, y: viewport.scale)
    }

    private func resetZoom() {
        viewport = ZoomViewport()
        updateCover(animated: false)
    }

    private func isActive(_ recognizer: UIGestureRecognizer?) -> Bool {
        recognizer?.state == .began || recognizer?.state == .changed
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            cancelTrackpadTouch()
            if !isActive(twoFingerPan) { startTwoFingerGesture() }
        case .changed:
            guard intent.update(travelled: travelled, scale: pinch.scale) == .zoom else { return }
            if !zooming {
                // Start from here, so the picture does not jump by what the fingers did while undecided.
                zooming = true
                pinchStartScale = viewport.scale / max(pinch.scale, 0.01)
            }
            viewport.setScale(pinchStartScale * pinch.scale, viewSize: bounds.size)
            followPointer()
        default:
            zooming = false
            // Back at full size the picture takes its place above the keyboard again.
            updateCover(animated: true)
        }
    }

    private func startTwoFingerGesture() {
        intent = TwoFingerIntent(zoomAllowed: trackpad)
        travelled = 0
        scrollSent = false
        zooming = false
    }

    /// iOS would otherwise take three-finger swipes for its own undo and redo.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        let direction: TrackpadSwipe.Direction
        switch swipe.direction {
        case .left: direction = .left
        case .right: direction = .right
        case .up: direction = .up
        default: direction = .down
        }
        // Whatever the first finger started is not a click or a drag after all.
        cancelTrackpadTouch()
        release(nil)
        for message in TrackpadSwipe.messages(fingers: 3, direction: direction) { onControl?(message) }
    }

    /// Two fingers tapped: the secondary button, at the pointer or where the fingers landed.
    @objc private func secondaryTap(_ tap: UITapGestureRecognizer) {
        let n: (x: UInt16, y: UInt16)
        if trackpad {
            n = pointer.normalized
        } else {
            guard let touched = InputCapture.normalized(tap.location(in: self), viewSize: bounds.size, pictureSize: pictureSize) else { return }
            n = touched
            pointer.place(x: n.x, y: n.y)
            onInput?(.pointer(x: n.x, y: n.y))
        }
        onControl?(.button(index: 1, down: true, x: n.x, y: n.y, clicks: 1))
        onControl?(.button(index: 1, down: false, x: n.x, y: n.y, clicks: 1))
    }

    @objc private func fourFingerPinched(_ recognizer: FourFingerPinchRecognizer) {
        guard recognizer.state == .recognized, let result = recognizer.result else { return }
        cancelTrackpadTouch()
        release(nil)
        onControl?(.systemAction(result == .pinchedIn ? .apps : .showDesktop))
    }

    /// A two-finger swipe that began at the right edge and is not a scroll.
    private var edgeSwipe = false

    @objc private func scroll(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: superview)
        if pan.state == .began, pan.numberOfTouches == 2, let width = superview?.bounds.width {
            // Both fingers started at the right edge, moving in: the Mac's notification centre.
            let start = pan.location(in: superview).x - translation.x
            edgeSwipe = start > width - 70 && translation.x < 0 && abs(translation.x) > abs(translation.y)
            if edgeSwipe { onControl?(.systemAction(.notificationCenter)) }
        }
        if edgeSwipe {
            if pan.state == .ended || pan.state == .cancelled || pan.state == .failed { edgeSwipe = false }
            return
        }
        pan.setTranslation(.zero, in: superview)
        let ended = pan.state != .began && pan.state != .changed
        let dx = Int16(clamping: Int(translation.x.rounded())), dy = Int16(clamping: Int(translation.y.rounded()))
        // A mouse wheel has no fingers to tell apart.
        guard pan === twoFingerPan else {
            let phase: UInt8 = pan.state == .began ? 1 : pan.state == .changed ? 4 : pan.state == .ended ? 8 : 16
            onInput?(.scroll(dx: dx, dy: dy, phase: phase, momentum: 0))
            return
        }
        if pan.state == .began, !isActive(pinch) { startTwoFingerGesture() }
        travelled += hypot(translation.x, translation.y)
        let scale = isActive(pinch) ? pinch.scale : 1
        guard intent.update(travelled: travelled, scale: scale) == .scroll else { return }
        if ended {
            if scrollSent { onInput?(.scroll(dx: dx, dy: dy, phase: pan.state == .ended ? 8 : 16, momentum: 0)) }
            scrollSent = false
        } else {
            onInput?(.scroll(dx: dx, dy: dy, phase: scrollSent ? 4 : 1, momentum: 0))
            scrollSent = true
        }
    }
}

extension VideoView: UIGestureRecognizerDelegate {
    /// Two fingers often land a moment before the third; the scroll that starts then must not
    /// shut the three-finger swipe out.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UISwipeGestureRecognizer || other is UISwipeGestureRecognizer
            || gestureRecognizer is FourFingerPinchRecognizer || other is FourFingerPinchRecognizer
            // Scroll and zoom watch the same two fingers; which one it is gets decided as they move.
            || (gestureRecognizer === pinch && other === twoFingerPan) || (gestureRecognizer === twoFingerPan && other === pinch)
    }
}

extension VideoView: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        .hidden()
    }
}

extension VideoView: UIKeyInput {
    // Always true so the delete key keeps working: the text lives on the Mac, not here.
    var hasText: Bool { true }
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onDelete?() }
}

/// SwiftUI owns the geometry of the view it is handed and puts its transform back whenever it lays
/// out again, which the keyboard coming up always causes. The picture therefore lives one level
/// down, where its zoom and slide are its own.
final class VideoHolder: UIView {
    private let video: VideoView

    init(video: VideoView) {
        self.video = video
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        addSubview(video)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Bounds and centre, never frame: the picture may be scaled and shifted.
        video.bounds = CGRect(origin: .zero, size: bounds.size)
        video.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

struct VideoSurface: UIViewRepresentable {
    let view: VideoView
    func makeUIView(context: Context) -> VideoHolder { VideoHolder(video: view) }
    func updateUIView(_ uiView: VideoHolder, context: Context) {}
}
