import CoreGraphics
import Testing
import RemoteKit
@testable import RemoteClientCore

@Suite struct TrackpadPointerTests {
    private let picture = CGSize(width: 400, height: 200)

    @Test func startsInTheMiddleOfThePicture() {
        let pointer = TrackpadPointer()
        #expect(pointer.normalized.x == 32768 && pointer.normalized.y == 32768)
    }

    @Test func aSlowMoveCoversTheSameShareOfThePictureAsTheFinger() {
        var pointer = TrackpadPointer()
        // One point at a time is too slow for any acceleration: 40 points of 400 is a tenth.
        for _ in 0..<40 { _ = pointer.move(dx: 1, dy: 0, pictureSize: picture, zoom: 1) }
        #expect(abs(pointer.x - 0.6) < 0.001)
        #expect(pointer.y == 0.5)
    }

    @Test func aFastMoveGoesFurtherThanTheSameDistanceMovedSlowly() {
        var slow = TrackpadPointer(), fast = TrackpadPointer()
        for _ in 0..<30 { _ = slow.move(dx: 1, dy: 0, pictureSize: picture, zoom: 1) }
        _ = fast.move(dx: 30, dy: 0, pictureSize: picture, zoom: 1)
        #expect(fast.x > slow.x)
    }

    @Test func zoomingInMakesTheSameFingerMoveFiner() {
        var plain = TrackpadPointer(), zoomed = TrackpadPointer()
        _ = plain.move(dx: 1, dy: 1, pictureSize: picture, zoom: 1)
        _ = zoomed.move(dx: 1, dy: 1, pictureSize: picture, zoom: 2)
        #expect(abs((zoomed.x - 0.5) * 2 - (plain.x - 0.5)) < 0.0001)
    }

    @Test func thePointerStopsAtTheEdges() {
        var pointer = TrackpadPointer()
        let n = pointer.move(dx: -5000, dy: 5000, pictureSize: picture, zoom: 1)
        #expect(n.x == 0 && n.y == 65535)
    }

    @Test func placingItFollowsADirectTouch() {
        var pointer = TrackpadPointer()
        pointer.place(x: 0, y: 65535)
        #expect(pointer.x == 0 && pointer.y == 1)
    }
}

@Suite struct TrackpadGestureTests {
    private let origin = CGPoint(x: 100, y: 100)

    @Test func aQuickTouchWithoutMovingIsAClick() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        #expect(gesture.ended(time: 0.1) == [.click(count: 1)])
    }

    @Test func aLongStillTouchIsNotAClick() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        #expect(gesture.ended(time: 0.8).isEmpty)
    }

    @Test func draggingAFingerMovesThePointerWithoutClicking() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        // The first few points are slack so a tap that wobbles is still a tap.
        #expect(gesture.moved(to: CGPoint(x: 103, y: 100), time: 0.02).isEmpty)
        #expect(gesture.moved(to: CGPoint(x: 120, y: 100), time: 0.04).isEmpty)
        #expect(gesture.moved(to: CGPoint(x: 130, y: 95), time: 0.06) == [.move(dx: 10, dy: -5)])
        #expect(gesture.ended(time: 0.1).isEmpty)
    }

    @Test func twoQuickTapsAreADoubleClick() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        #expect(gesture.ended(time: 0.05) == [.click(count: 1)])
        gesture.began(at: origin, time: 0.2)
        #expect(gesture.ended(time: 0.25) == [.click(count: 2)])
    }

    @Test func tapsFarApartInTimeAreSeparateClicks() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        _ = gesture.ended(time: 0.05)
        gesture.began(at: origin, time: 1)
        #expect(gesture.ended(time: 1.05) == [.click(count: 1)])
    }

    @Test func aTapFollowedAtOnceByADragHoldsTheButtonDown() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        _ = gesture.ended(time: 0.05)
        gesture.began(at: origin, time: 0.2)
        #expect(gesture.moved(to: CGPoint(x: 120, y: 100), time: 0.25) == [.dragBegan])
        #expect(gesture.moved(to: CGPoint(x: 125, y: 100), time: 0.3) == [.move(dx: 5, dy: 0)])
        #expect(gesture.ended(time: 0.6) == [.dragEnded])
        // The drag does not count as a tap for what follows.
        gesture.began(at: origin, time: 0.7)
        #expect(gesture.ended(time: 0.75) == [.click(count: 1)])
    }

    @Test func aCancelledDragLetsGoOfTheButton() {
        var gesture = TrackpadGesture()
        gesture.began(at: origin, time: 0)
        _ = gesture.ended(time: 0.05)
        gesture.began(at: origin, time: 0.2)
        _ = gesture.moved(to: CGPoint(x: 120, y: 100), time: 0.25)
        #expect(gesture.cancelled() == [.dragEnded])
        #expect(gesture.cancelled().isEmpty)
    }
}

@Suite struct ZoomViewportTests {
    private let view = CGSize(width: 800, height: 400)

    @Test func startsUnzoomed() {
        let viewport = ZoomViewport()
        #expect(viewport.scale == 1 && viewport.offset == .zero)
    }

    @Test func scaleStaysBetweenOneAndFour() {
        var viewport = ZoomViewport()
        viewport.setScale(9, viewSize: view)
        #expect(viewport.scale == 4)
        viewport.setScale(0.2, viewSize: view)
        #expect(viewport.scale == 1 && viewport.offset == .zero)
    }

    @Test func aPointNearTheEdgeIsBroughtIntoView() {
        var viewport = ZoomViewport()
        viewport.setScale(2, viewSize: view)
        // At 2x about the centre, x = 650 would sit at 900: off screen.
        viewport.keepVisible(CGPoint(x: 650, y: 200), viewSize: view, margin: 60)
        let screenX = 400 + 2 * (650 - 400) + viewport.offset.width
        #expect(screenX == 740)
        #expect(viewport.offset.height == 0)
    }

    @Test func thePictureNeverSlidesPastItsOwnEdge() {
        var viewport = ZoomViewport()
        viewport.setScale(2, viewSize: view)
        viewport.keepVisible(CGPoint(x: 800, y: 400), viewSize: view, margin: 60)
        // At 2x the picture can shift by at most half the view each way.
        #expect(viewport.offset.width == -400 && viewport.offset.height == -200)
    }

    @Test func aPointAlreadyInViewMovesNothing() {
        var viewport = ZoomViewport()
        viewport.setScale(2, viewSize: view)
        viewport.keepVisible(CGPoint(x: 400, y: 200), viewSize: view, margin: 60)
        #expect(viewport.offset == .zero)
    }

    @Test func zoomingOutPullsTheOffsetBackInsideItsLimits() {
        var viewport = ZoomViewport()
        viewport.setScale(4, viewSize: view)
        viewport.keepVisible(CGPoint(x: 800, y: 400), viewSize: view, margin: 60)
        viewport.setScale(2, viewSize: view)
        #expect(abs(viewport.offset.width) <= 400 && abs(viewport.offset.height) <= 200)
    }

    @Test func thePictureRectIsTheAspectFitArea() {
        let rect = InputCapture.pictureRect(viewSize: CGSize(width: 800, height: 600), pictureSize: PixelSize(width: 1600, height: 800))
        #expect(rect == CGRect(x: 0, y: 100, width: 800, height: 400))
    }
}

@Suite struct TrackpadSwipeTests {
    private func keys(_ direction: TrackpadSwipe.Direction, fingers: Int = 3) -> [ControlMessage] {
        TrackpadSwipe.messages(fingers: fingers, direction: direction)
    }

    private func chord(_ code: UInt16) -> [ControlMessage] {
        [.key(code: 0x3B, down: true, flags: 0x40000), .key(code: code, down: true, flags: 0x40000),
         .key(code: code, down: false, flags: 0x40000), .key(code: 0x3B, down: false, flags: 0)]
    }

    @Test func swipingLeftBringsTheDesktopOnTheRight() {
        // The content follows the fingers, as on the Mac's own trackpad.
        #expect(keys(.left) == chord(124))
    }

    @Test func swipingRightBringsTheDesktopOnTheLeft() {
        #expect(keys(.right) == chord(123))
    }

    @Test func swipingUpOpensMissionControl() {
        #expect(keys(.up) == chord(126))
    }

    @Test func swipingDownShowsTheAppsWindows() {
        #expect(keys(.down) == chord(125))
    }

    @Test func otherFingerCountsDoNothing() {
        #expect(keys(.left, fingers: 2).isEmpty)
        #expect(keys(.left, fingers: 4).isEmpty)
    }
}

@Suite struct FingerPinchTests {
    /// Four fingers on a circle of the given radius around (200, 200).
    private func fingers(_ radius: CGFloat) -> [CGPoint] {
        [CGPoint(x: 200 - radius, y: 200), CGPoint(x: 200 + radius, y: 200), CGPoint(x: 200, y: 200 - radius), CGPoint(x: 200, y: 200 + radius)]
    }

    @Test func fingersClosingInIsAPinch() {
        var pinch = FingerPinch()
        pinch.began(fingers(100))
        #expect(pinch.moved(fingers(90)) == nil)
        #expect(pinch.moved(fingers(60)) == .pinchedIn)
    }

    @Test func fingersMovingApartIsASpread() {
        var pinch = FingerPinch()
        pinch.began(fingers(60))
        #expect(pinch.moved(fingers(95)) == .spread)
    }

    @Test func oneGestureReportsOnce() {
        var pinch = FingerPinch()
        pinch.began(fingers(100))
        #expect(pinch.moved(fingers(50)) == .pinchedIn)
        #expect(pinch.moved(fingers(30)) == nil)
        #expect(pinch.moved(fingers(200)) == nil)
    }

    @Test func fingersSlidingTogetherAcrossTheScreenAreNeither() {
        var pinch = FingerPinch()
        pinch.began(fingers(80))
        let slid = fingers(80).map { CGPoint(x: $0.x + 150, y: $0.y) }
        #expect(pinch.moved(slid) == nil)
    }

    @Test func fewerThanFourFingersAreIgnored() {
        var pinch = FingerPinch()
        pinch.began(Array(fingers(100).prefix(3)))
        #expect(pinch.moved(Array(fingers(40).prefix(3))) == nil)
    }
}

@Suite struct CoveredViewportTests {
    private let view = CGSize(width: 800, height: 400)

    @Test func withoutAKeyboardAnUnzoomedPictureStaysPut() {
        var viewport = ZoomViewport()
        viewport.slide(dy: -100, viewSize: view)
        #expect(viewport.offset == .zero)
    }

    @Test func thePictureSlidesUpByAsMuchAsTheKeyboardCovers() {
        var viewport = ZoomViewport()
        viewport.setCover(180, viewSize: view)
        viewport.slide(dy: -500, viewSize: view)
        #expect(viewport.offset.height == -180)
        viewport.slide(dy: 900, viewSize: view)
        #expect(viewport.offset.height == 0)
    }

    @Test func aPointerUnderTheKeyboardPullsThePictureUp() {
        var viewport = ZoomViewport()
        viewport.setCover(180, viewSize: view)
        // Visible height is 220; a point at y 350 is under the keyboard.
        viewport.keepVisible(CGPoint(x: 400, y: 350), viewSize: view, margin: 40)
        #expect(viewport.offset.height == -170)
        // A point near the top brings it back down.
        viewport.keepVisible(CGPoint(x: 400, y: 20), viewSize: view, margin: 40)
        #expect(viewport.offset.height == 0)
    }

    @Test func closingTheKeyboardPutsThePictureBack() {
        var viewport = ZoomViewport()
        viewport.setCover(180, viewSize: view)
        viewport.slide(dy: -180, viewSize: view)
        viewport.setCover(0, viewSize: view)
        #expect(viewport.offset == .zero)
    }

    @Test func zoomAndKeyboardAddUp() {
        var viewport = ZoomViewport()
        viewport.setScale(2, viewSize: view)
        viewport.setCover(100, viewSize: view)
        viewport.slide(dy: -1_000, viewSize: view)
        // Half the extra height from the zoom, plus what the keyboard covers.
        #expect(viewport.offset.height == -300)
    }
}

@Suite struct DirectPressTests {
    private let p = CGPoint(x: 100, y: 100)

    @Test func aTapIsOneClickWhereItLanded() {
        var press = DirectPress()
        #expect(press.began(at: p, time: 0).isEmpty)
        #expect(press.ended(at: p, time: 0.05) == [.down(p), .up(p)])
    }

    @Test func aSecondFingerMeansThereWasNoClickAtAll() {
        var press = DirectPress()
        _ = press.began(at: p, time: 0)
        #expect(press.cancelled().isEmpty)
        #expect(press.ended(at: p, time: 0.2).isEmpty)
    }

    @Test func movingAwayStartsADragFromWhereTheFingerLanded() {
        var press = DirectPress()
        _ = press.began(at: p, time: 0)
        #expect(press.moved(to: CGPoint(x: 103, y: 100), time: 0.02).isEmpty)
        let far = CGPoint(x: 130, y: 100)
        #expect(press.moved(to: far, time: 0.04) == [.down(p), .move(far)])
        #expect(press.moved(to: CGPoint(x: 140, y: 100), time: 0.06) == [.move(CGPoint(x: 140, y: 100))])
        #expect(press.ended(at: CGPoint(x: 140, y: 100), time: 0.1) == [.up(CGPoint(x: 140, y: 100))])
    }

    @Test func holdingStillPressesAfterAShortWait() {
        var press = DirectPress()
        _ = press.began(at: p, time: 0)
        #expect(press.held(time: 0.05).isEmpty)
        #expect(press.held(time: 0.13) == [.down(p)])
        #expect(press.held(time: 0.3).isEmpty)
        #expect(press.ended(at: p, time: 1) == [.up(p)])
    }

    @Test func aGestureThatTakesOverAfterThePressLetsGo() {
        var press = DirectPress()
        _ = press.began(at: p, time: 0)
        _ = press.held(time: 0.2)
        #expect(press.cancelled() == [.up(p)])
    }
}

@Suite struct TwoFingerIntentTests {
    @Test func fingersMovingTogetherScroll() {
        var intent = TwoFingerIntent()
        #expect(intent.update(travelled: 5, scale: 1.02) == .undecided)
        #expect(intent.update(travelled: 14, scale: 1.03) == .scroll)
        // A little spread later does not turn the scroll into a zoom.
        #expect(intent.update(travelled: 40, scale: 1.5) == .scroll)
    }

    @Test func fingersMovingApartZoom() {
        var intent = TwoFingerIntent()
        #expect(intent.update(travelled: 4, scale: 1.2) == .zoom)
        #expect(intent.update(travelled: 200, scale: 1.2) == .zoom)
    }

    @Test func withoutZoomEverythingIsAScroll() {
        var intent = TwoFingerIntent(zoomAllowed: false)
        #expect(intent.update(travelled: 1, scale: 2) == .scroll)
    }

    @Test func theNextGestureDecidesAfresh() {
        var intent = TwoFingerIntent()
        _ = intent.update(travelled: 30, scale: 1)
        intent.reset()
        #expect(intent.update(travelled: 0, scale: 0.7) == .zoom)
    }
}

@Suite struct PictureAboveCoverTests {
    private let view = CGSize(width: 400, height: 800)

    @Test func aPictureThatFitsSitsJustAboveTheCover() {
        var viewport = ZoomViewport()
        viewport.setCover(400, viewSize: view)
        #expect(viewport.fits(pictureHeight: 250, viewSize: view))
        let moved = viewport.seatAboveCover(pictureHeight: 250, viewSize: view)
        #expect(moved)
        // Its bottom was at 525; the cover starts at 400 and it stops 8 short of that.
        #expect(viewport.offset == CGSize(width: 0, height: -133))
    }

    @Test func aPictureAlreadyClearOfTheCoverStaysPut() {
        var viewport = ZoomViewport()
        viewport.setCover(100, viewSize: view)
        let moved = viewport.seatAboveCover(pictureHeight: 250, viewSize: view)
        #expect(moved)
        #expect(viewport.offset == .zero)
    }

    @Test func aPictureTooTallForTheOpenPartIsLeftToSlide() {
        var viewport = ZoomViewport()
        viewport.setCover(500, viewSize: view)
        #expect(!viewport.fits(pictureHeight: 350, viewSize: view))
        let moved350 = viewport.seatAboveCover(pictureHeight: 350, viewSize: view)
        #expect(!moved350)
        #expect(viewport.offset == .zero)
    }

    @Test func aZoomedPictureIsNeverMovedOutOfTheUsersHands() {
        var viewport = ZoomViewport()
        viewport.setCover(400, viewSize: view)
        viewport.setScale(2, viewSize: view)
        #expect(!viewport.fits(pictureHeight: 250, viewSize: view))
    }

    @Test func withNothingCoveringTheViewThereIsNothingToDo() {
        var viewport = ZoomViewport()
        let moved250 = viewport.seatAboveCover(pictureHeight: 250, viewSize: view)
        #expect(!moved250)
        #expect(viewport.offset == .zero)
    }
}
