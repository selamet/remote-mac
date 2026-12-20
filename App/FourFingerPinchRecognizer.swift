import RemoteClientCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Four fingers closing in or moving apart. The system's own pinch recogniser follows two
/// fingers only, and a pan would not start: in a pinch the hand's centre hardly moves.
final class FourFingerPinchRecognizer: UIGestureRecognizer {
    private(set) var result: FingerPinch.Result?
    private var pinch = FingerPinch()
    private var fingers: [UITouch] = []

    private var points: [CGPoint] { fingers.map { $0.location(in: view?.window) } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        fingers.append(contentsOf: touches)
        if fingers.count == 4 { pinch.began(points) }
        if fingers.count > 5 { state = .failed }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard fingers.count >= 4, let found = pinch.moved(points) else { return }
        result = found
        state = .recognized
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    override func reset() {
        fingers = []
        result = nil
        pinch = FingerPinch()
    }
}
