import CoreGraphics
import Testing
@testable import VesperCore

@Suite("Screen Canvas Core Tests")
struct ScreenCanvasCoreTests {

    @Test("Double-tap and hold enters inking immediately and lifts with zero lag")
    func doubleTapAndGlideLifecycle() {
        var fsm = TrackpadInkStateMachine()

        // 1st light tap down -> up
        let a1 = fsm.handleTouchesBegan(
            activeTouchCount: 1,
            normalizedPoint: CGPoint(x: 0.50, y: 0.50),
            cursorPoint: CGPoint(x: 200, y: 200),
            timestamp: 1.00
        )
        #expect(a1 == .none)
        #expect(fsm.visualState == .hovering)

        let a2 = fsm.handleTouchesEnded(
            remainingTouchCount: 0,
            lastNormalizedPoint: CGPoint(x: 0.505, y: 0.502),
            timestamp: 1.08
        )
        #expect(a2 == .none)
        #expect(fsm.visualState == .armedForDoubleTap)

        // Synthetic Clicking=1 mouseDown echo right after lift must be ignored
        let echo = fsm.handleMouseDown(cursorPoint: CGPoint(x: 200, y: 200), pressure: 0, timestamp: 1.09)
        #expect(echo == .none)

        // 2nd light touch down within 320ms -> immediate beginStroke!
        let a3 = fsm.handleTouchesBegan(
            activeTouchCount: 1,
            normalizedPoint: CGPoint(x: 0.51, y: 0.50),
            cursorPoint: CGPoint(x: 204, y: 202),
            timestamp: 1.18
        )
        #expect(a3 == .beginStroke(point: CGPoint(x: 204, y: 202), pressure: nil))
        #expect(fsm.isInking)

        // Gliding emits extendStroke via mouseMoved
        let a4 = fsm.handleMouseMoved(cursorPoint: CGPoint(x: 260, y: 240), timestamp: 1.24)
        #expect(a4 == .extendStroke(point: CGPoint(x: 260, y: 240), pressure: nil))

        // Lifting finger immediately stops stroke (0ms delay) and returns to idle
        let a5 = fsm.handleTouchesEnded(
            remainingTouchCount: 0,
            lastNormalizedPoint: CGPoint(x: 0.65, y: 0.58),
            timestamp: 1.30
        )
        #expect(a5 == .endStroke)
        #expect(!fsm.isInking)
        #expect(fsm.visualState == .hovering)
    }

    @Test("Normal gliding touch does not falsely arm double-tap")
    func normalGlideDoesNotArm() {
        var fsm = TrackpadInkStateMachine()

        _ = fsm.handleTouchesBegan(
            activeTouchCount: 1,
            normalizedPoint: CGPoint(x: 0.2, y: 0.2),
            cursorPoint: CGPoint(x: 100, y: 100),
            timestamp: 1.00
        )
        // Drift > 0.055 normalized units -> normal cursor movement
        _ = fsm.handleTouchesMoved(
            activeTouchCount: 1,
            normalizedPoint: CGPoint(x: 0.45, y: 0.2),
            cursorPoint: CGPoint(x: 300, y: 100),
            timestamp: 1.06
        )
        _ = fsm.handleTouchesEnded(
            remainingTouchCount: 0,
            lastNormalizedPoint: CGPoint(x: 0.45, y: 0.2),
            timestamp: 1.10
        )
        #expect(fsm.visualState == .hovering)

        // Next touch should NOT start inking
        let next = fsm.handleTouchesBegan(
            activeTouchCount: 1,
            normalizedPoint: CGPoint(x: 0.45, y: 0.2),
            cursorPoint: CGPoint(x: 300, y: 100),
            timestamp: 1.18
        )
        #expect(next == .none)
        #expect(!fsm.isInking)
    }

    @Test("Multi-finger touch cleanly ends touch inking without jump lines")
    func multiFingerGuard() {
        var fsm = TrackpadInkStateMachine()
        _ = fsm.handleTouchesBegan(activeTouchCount: 1, normalizedPoint: CGPoint(x: 0.5, y: 0.5), cursorPoint: CGPoint(x: 10, y: 10), timestamp: 1.0)
        _ = fsm.handleTouchesEnded(remainingTouchCount: 0, lastNormalizedPoint: CGPoint(x: 0.5, y: 0.5), timestamp: 1.05)
        let begin = fsm.handleTouchesBegan(activeTouchCount: 1, normalizedPoint: CGPoint(x: 0.5, y: 0.5), cursorPoint: CGPoint(x: 10, y: 10), timestamp: 1.12)
        #expect(begin == .beginStroke(point: CGPoint(x: 10, y: 10), pressure: nil))

        // Second finger lands -> immediately end stroke
        let multi = fsm.handleTouchesBegan(activeTouchCount: 2, normalizedPoint: CGPoint(x: 0.6, y: 0.5), cursorPoint: CGPoint(x: 80, y: 10), timestamp: 1.20)
        #expect(multi == .endStroke)
        #expect(!fsm.isInking)
    }

    @Test("Hold Space key provides instant click-free continuous inking")
    func holdSpaceToInk() {
        var fsm = TrackpadInkStateMachine()
        let down = fsm.handleSpaceKeyDown(cursorPoint: CGPoint(x: 50, y: 60))
        #expect(down == .beginStroke(point: CGPoint(x: 50, y: 60), pressure: nil))
        let move = fsm.handleMouseMoved(cursorPoint: CGPoint(x: 90, y: 110), timestamp: 2.0)
        #expect(move == .extendStroke(point: CGPoint(x: 90, y: 110), pressure: nil))
        let up = fsm.handleSpaceKeyUp()
        #expect(up == .endStroke)
        #expect(!fsm.isInking)
    }

    @Test("Ink outline polygon, whole-stroke eraser, undo/redo, and capture region math")
    func documentAndGeometryOperations() {
        let doc = ScreenCanvasDocument()
        doc.activeTool = .pen
        doc.beginStroke(at: CGPoint(x: 100, y: 100), timestamp: 1.0)
        doc.extendStroke(to: CGPoint(x: 140, y: 120), timestamp: 1.02)
        doc.extendStroke(to: CGPoint(x: 200, y: 150), timestamp: 1.05)
        doc.endStroke(timestamp: 1.06)

        #expect(doc.strokes.count == 1)
        let poly = CanvasStrokeGeometry.inkOutlinePolygon(points: doc.strokes[0].points, baseSize: 4.0)
        #expect(poly.count >= 8)

        let capture = CanvasStrokeGeometry.captureRegion(
            for: doc.strokes,
            within: CGRect(x: 0, y: 0, width: 1440, height: 900)
        )
        #expect(capture != nil)
        if let capture {
            #expect(capture.width >= 280)
            #expect(capture.height >= 180)
            #expect(capture.contains(CGPoint(x: 150, y: 125)))
        }

        // Whole-stroke erase near midpoint
        doc.activeTool = .eraser
        doc.beginStroke(at: CGPoint(x: 145, y: 122), timestamp: 1.2)
        doc.endStroke(timestamp: 1.21)
        #expect(doc.strokes.isEmpty)

        // Undo restores erased stroke
        doc.undo()
        #expect(doc.strokes.count == 1)
        doc.redo()
        #expect(doc.strokes.isEmpty)
    }

    @Test("Follow-scroll translates ink upward on downward scroll and filters on-screen capture strokes")
    func followScrollOffsetAndOnScreenFiltering() {
        let doc = ScreenCanvasDocument()
        doc.followScrollEnabled = true
        let screenBounds = CGRect(x: 0, y: 0, width: 1280, height: 832)

        // Draw Stroke 1 near top of screen (y = 700)
        doc.beginStroke(at: CGPoint(x: 300, y: 700), timestamp: 1.0)
        doc.extendStroke(to: CGPoint(x: 420, y: 710), timestamp: 1.04)
        doc.endStroke(timestamp: 1.05)

        // Scroll down (scrollingDeltaY < 0 -> content moves UP in non-flipped AppKit coordinates)
        // Horizontal drift (scrollingDeltaX = -45) must be ignored so PDF/webpage ink never shifts sideways.
        doc.applyScrollDelta(scrollingDeltaX: -45, scrollingDeltaY: -300)
        #expect(doc.viewportOffset.x == 0)
        #expect(doc.viewportOffset.y == 300)

        // Predominantly horizontal swipe must not jitter vertical offset
        doc.applyScrollDelta(scrollingDeltaX: -60, scrollingDeltaY: -1.5)
        #expect(doc.viewportOffset.x == 0)
        #expect(doc.viewportOffset.y == 300)

        // Stroke 1 is now scrolled off the top edge (700 + 300 = 1000 > 832)
        let afterScroll = doc.onScreenStrokesInViewCoordinates(at: 1.2, viewBounds: screenBounds)
        #expect(afterScroll.isEmpty)

        // Draw Stroke 2 on the newly revealed page (screen y = 400 -> doc y = 100)
        doc.beginStroke(at: CGPoint(x: 300, y: 400), timestamp: 1.3)
        doc.extendStroke(to: CGPoint(x: 380, y: 420), timestamp: 1.35)
        doc.endStroke(timestamp: 1.36)

        let visibleNow = doc.onScreenStrokesInViewCoordinates(at: 1.4, viewBounds: screenBounds)
        #expect(visibleNow.count == 1)
        #expect(abs(visibleNow[0].points[0].y - 400) < 0.01)

        // Scroll back up -> Stroke 1 glides right back to y = 700!
        doc.applyScrollDelta(scrollingDeltaX: 0, scrollingDeltaY: 300)
        #expect(doc.viewportOffset.y == 0)
        let backAtTop = doc.onScreenStrokesInViewCoordinates(at: 1.5, viewBounds: screenBounds)
        #expect(backAtTop.count == 2)

        // Erase Stroke 2 at its current view position (y = 100)
        doc.activeTool = .eraser
        doc.beginStroke(at: CGPoint(x: 300, y: 100), timestamp: 1.6)
        doc.endStroke(timestamp: 1.61)
        #expect(doc.strokes.count == 1)
    }

    @Test("Text annotations support add, edit, drag, unified undo/redo, eraser, follow-scroll, and capture framing")
    func textAnnotationLifecycle() {
        let doc = ScreenCanvasDocument()
        let screenBounds = CGRect(x: 0, y: 0, width: 1280, height: 832)

        // Blank text is ignored
        let blank = doc.addTextItem(
            text: "   \n ",
            atViewTopLeft: CGPoint(x: 120, y: 500),
            measuredSize: CGSize(width: 80, height: 32),
            timestamp: 1.0
        )
        #expect(blank == nil)
        #expect(doc.textItems.isEmpty)

        // Add text item
        doc.activeTool = .text
        doc.activeColor = .amber
        doc.adjustStrokeWidth(delta: 1.0) // 20 -> 22
        #expect(doc.textFontSize == 22.0)

        let added = doc.addTextItem(
            text: "这里要注意边界条件",
            atViewTopLeft: CGPoint(x: 200, y: 600),
            measuredSize: CGSize(width: 180, height: 36),
            timestamp: 1.1
        )
        #expect(added != nil)
        #expect(doc.textItems.count == 1)
        #expect(doc.hasVisibleInk(at: 1.2) == true)

        // Hit-test inside box (origin is top-left (200, 600), height 36 -> y in [564, 600])
        let hit = doc.hitTestTextItem(at: CGPoint(x: 250, y: 580))
        #expect(hit?.id == added?.id)

        // Move item with single undo snapshot
        if let id = added?.id {
            doc.beginMovingTextItem()
            doc.moveTextItem(id: id, byDelta: CGSize(width: 40, height: -50))
            #expect(doc.textItems[0].origin == CGPoint(x: 240, y: 550))

            // Update content & color
            doc.updateTextItem(
                id: id,
                text: "边界条件已验证",
                color: .mint,
                fontSize: 24.0,
                measuredSize: CGSize(width: 170, height: 38)
            )
            #expect(doc.textItems[0].text == "边界条件已验证")
            #expect(doc.textItems[0].color == .mint)
        }

        // Follow-scroll shifts text rect upward on downward scroll
        doc.applyScrollDelta(scrollingDeltaX: 0, scrollingDeltaY: -100)
        let onScreenRects = doc.onScreenTextRectsInViewCoordinates(viewBounds: screenBounds)
        #expect(onScreenRects.count == 1)
        #expect(abs(onScreenRects[0].maxY - 650) < 0.01)

        // Capture region frames text-only annotations cleanly
        let capture = CanvasStrokeGeometry.captureRegion(
            for: [],
            additionalRects: onScreenRects,
            within: screenBounds
        )
        #expect(capture != nil)
        if let capture {
            #expect(capture.contains(CGPoint(x: 260, y: 630)))
        }

        // Whole-item eraser erases text at its scrolled view position
        doc.activeTool = .eraser
        doc.beginStroke(at: CGPoint(x: 280, y: 630), timestamp: 1.5)
        doc.endStroke(timestamp: 1.51)
        #expect(doc.textItems.isEmpty)

        // Unified undo restores erased text -> previous text -> previous position -> empty
        doc.undo()
        #expect(doc.textItems.count == 1)
        #expect(doc.textItems[0].text == "边界条件已验证")
        doc.undo()
        #expect(doc.textItems[0].text == "这里要注意边界条件")
        doc.undo()
        #expect(doc.textItems[0].origin == CGPoint(x: 200, y: 600))
        doc.redo()
        #expect(doc.textItems[0].origin == CGPoint(x: 240, y: 550))
    }
}
