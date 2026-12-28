import AppKit
import OSLog
import QuartzCore
import VesperCore

/// Full-screen transparent CoreGraphics drawing view supporting:
/// - Windows-style indirect trackpad "Double-Tap & Glide" (`NSTouch` `.indirect`, 0ms lift lag)
/// - Hold-`Space` continuous click-free writing (ideal for multi-stroke math derivations)
/// - Standard click-drag / external mouse / Force Touch pressure
/// - Whole-stroke eraser, straight-line `Shift` snap, frosted dot-grid paper, and laser auto-fade
@MainActor
final class ScreenCanvasView: NSView {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "screenCanvas")
    private static let invisibleCursor: NSCursor = {
        let img = NSImage(size: NSSize(width: 1, height: 1))
        return NSCursor(image: img, hotSpot: .zero)
    }()

    let document: ScreenCanvasDocument
    private var inkFSM = TrackpadInkStateMachine()
    private var trackingArea: NSTrackingArea?
    private var cursorLocation: CGPoint?
    private var isShiftHeld: Bool = false
    private var suppressChromeForCapture: Bool = false
    private var fadeDisplayLink: CADisplayLink?
    private var hasLoggedFirstTouch = false

    // Marquee selection state for Snip-to-Floating-Pin
    var isSnipSelectionMode: Bool = false {
        didSet {
            if oldValue != isSnipSelectionMode {
                snipAnchorPoint = nil
                snipCurrentPoint = nil
                resetTransientInput()
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
            }
        }
    }
    private var snipAnchorPoint: CGPoint?
    private var snipCurrentPoint: CGPoint?

    var onDocumentChanged: (() -> Void)?
    var onInkingActivityChanged: ((Bool) -> Void)?
    var onVisualStateChanged: ((TrackpadInkVisualState) -> Void)?
    var onRequestTogglePassThrough: (() -> Void)?
    var onRequestToggleToolbar: (() -> Void)?
    var onRequestToggleSnipMode: (() -> Void)?
    var onRequestRestoreLastPin: (() -> Void)?
    var onRequestSaveSnapshot: (() -> Void)?
    var onRequestAskHiyori: (() -> Void)?
    var onRequestClose: (() -> Void)?
    var onSnipRectCompleted: ((CGRect) -> Void)?
    var onSnipModeCancelled: (() -> Void)?
    var onTwoFingerTouchDetected: (() -> Void)?
    var onDirectScrollWheel: ((NSEvent) -> Void)?

    init(frame frameRect: NSRect, document: ScreenCanvasDocument) {
        self.document = document
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard !document.isPassThrough else { return }
        if isSnipSelectionMode {
            addCursorRect(bounds, cursor: .crosshair)
        } else {
            // Hide the chunky system arrow over the drawing canvas so only our precision
            // pen-tip ring is visible; moving onto the floating toolbar restores the arrow automatically.
            addCursorRect(bounds, cursor: Self.invisibleCursor)
        }
    }

    func refreshCursorFromCurrentLocation() {
        guard !document.isPassThrough else { return }
        cursorLocation = currentCursorPoint()
        needsDisplay = true
    }

    func setSuppressChromeForCapture(_ suppress: Bool) {
        suppressChromeForCapture = suppress
        needsDisplay = true
    }

    func resetTransientInput() {
        let action = inkFSM.reset()
        applyInkAction(action, timestamp: CACurrentMediaTime())
        isShiftHeld = false
        onVisualStateChanged?(inkFSM.visualState)
        onInkingActivityChanged?(false)
        needsDisplay = true
    }

    func refreshCanvas() {
        updateFadeDisplayLink()
        needsDisplay = true
    }

    func stopDisplayLink() {
        fadeDisplayLink?.invalidate()
        fadeDisplayLink = nil
    }

    // MARK: - Indirect Trackpad Touch Events (Double-Tap & Glide)

    override func touchesBegan(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let touching = event.touches(matching: .touching, in: self)
        let norm = touching.first?.normalizedPosition
        let cursor = currentCursorPoint()
        cursorLocation = cursor

        if !hasLoggedFirstTouch {
            hasLoggedFirstTouch = true
            Self.logger.info("first indirect touchesBegan count=\(touching.count)")
        }

        let prevState = inkFSM.visualState
        let action = inkFSM.handleTouchesBegan(
            activeTouchCount: touching.count,
            normalizedPoint: norm,
            cursorPoint: cursor,
            timestamp: event.timestamp
        )
        if inkFSM.visualState != prevState {
            Self.logger.debug("touch state -> \(String(describing: self.inkFSM.visualState), privacy: .public)")
        }
        // Subtle MacBook Force Touch micro-haptic when double-tap pen-down engages (feels like pen touching paper!)
        if case .beginStroke = action {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()

        // The instant 2 fingers touch the trackpad, hand off to native scroll pass-through
        // BEFORE the very first scroll wheel delta fires so underlying apps scroll seamlessly.
        if touching.count == 2 && !isSnipSelectionMode {
            onTwoFingerTouchDetected?()
        }
    }

    override func touchesMoved(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let touching = event.touches(matching: .touching, in: self)
        let norm = touching.first?.normalizedPosition
        let cursor = currentCursorPoint()
        cursorLocation = cursor

        let action = inkFSM.handleTouchesMoved(
            activeTouchCount: touching.count,
            normalizedPoint: norm,
            cursorPoint: cursor,
            timestamp: event.timestamp
        )
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()
    }

    override func touchesEnded(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let remaining = event.touches(matching: .touching, in: self)
        let ended = event.touches(matching: .ended, in: self)
        let lastNorm = ended.first?.normalizedPosition ?? remaining.first?.normalizedPosition

        let action = inkFSM.handleTouchesEnded(
            remainingTouchCount: remaining.count,
            lastNormalizedPoint: lastNorm,
            timestamp: event.timestamp
        )
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()
    }

    override func touchesCancelled(with event: NSEvent) {
        let action = inkFSM.handleTouchesCancelled()
        applyInkAction(action, timestamp: CACurrentMediaTime())
        syncVisualFeedback()
    }

    override func scrollWheel(with event: NSEvent) {
        guard !document.isPassThrough, !isSnipSelectionMode else { return }
        // External mouse wheels (or trackpad scrolls arriving ahead of touchesBegan) drop
        // immediately into auto-scroll pass-through and forward this initial event to the app below.
        onDirectScrollWheel?(event)
    }

    // MARK: - Pointer & Mouse Events

    override func mouseMoved(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let pt = convert(event.locationInWindow, from: nil)
        cursorLocation = pt
        let action = inkFSM.handleMouseMoved(cursorPoint: pt, timestamp: event.timestamp)
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        cursorLocation = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        cursorLocation = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let pt = convert(event.locationInWindow, from: nil)
        cursorLocation = pt
        let hwPressure: Double? = event.pressure > 0.001 ? Double(event.pressure) : nil
        let action = inkFSM.handleMouseDown(
            cursorPoint: pt,
            pressure: hwPressure,
            timestamp: event.timestamp
        )
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let pt = convert(event.locationInWindow, from: nil)
        cursorLocation = pt
        let hwPressure: Double? = event.pressure > 0.001 ? Double(event.pressure) : nil
        let action = inkFSM.handleMouseDragged(cursorPoint: pt, pressure: hwPressure)
        applyInkAction(action, timestamp: event.timestamp)
        syncVisualFeedback()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !document.isPassThrough else { return }
        let pt = convert(event.locationInWindow, from: nil)
        cursorLocation = pt
        let action = inkFSM.handleMouseUp(cursorPoint: pt, timestamp: event.timestamp)
        if case .beginStroke(let dotPoint, let pressure) = action {
            if !isSnipSelectionMode {
                // Intentional single click dot -> commit immediately as a 1-point stroke.
                let now = CACurrentMediaTime()
                document.beginStroke(at: dotPoint, timestamp: now, pressure: pressure, straightLine: false)
                document.endStroke(at: dotPoint, timestamp: now)
                onDocumentChanged?()
                updateFadeDisplayLink()
                needsDisplay = true
            }
        } else {
            applyInkAction(action, timestamp: event.timestamp)
        }
        syncVisualFeedback()
    }

    // MARK: - Keyboard Shortcuts & Hold-Space-to-Ink

    override func flagsChanged(with event: NSEvent) {
        isShiftHeld = event.modifierFlags.contains(.shift)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Command shortcuts (Undo / Redo / Save Snapshot)
        if flags.contains(.command), !flags.contains(.option), !flags.contains(.control) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "z" {
                if flags.contains(.shift) {
                    document.redo()
                } else {
                    document.undo()
                }
                onDocumentChanged?()
                refreshCanvas()
                return
            }
            if key == "s" {
                onRequestSaveSnapshot?()
                return
            }
            return
        }

        // Ignore other modified combos except Shift
        if !flags.subtracting([.shift, .capsLock]).isEmpty {
            return
        }

        switch event.keyCode {
        case 53: // Escape -> cancel snip mode first, otherwise close canvas
            if isSnipSelectionMode {
                onSnipModeCancelled?()
            } else {
                onRequestClose?()
            }
            return
        case 48: // Tab -> toggle pass-through mode
            onRequestTogglePassThrough?()
            return
        case 36, 76: // Return / Enter -> Ask Hiyori with current annotations
            if !isSnipSelectionMode {
                onRequestAskHiyori?()
            }
            return
        case 51, 117: // Delete / Forward Delete -> clear all
            document.clearAll()
            onDocumentChanged?()
            refreshCanvas()
            return
        case 49: // Space -> Hold-to-Ink (or Hold-to-Marquee in snip mode)
            if !event.isARepeat && !document.isPassThrough {
                let pt = currentCursorPoint()
                cursorLocation = pt
                let action = inkFSM.handleSpaceKeyDown(cursorPoint: pt)
                if case .beginStroke = action {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                applyInkAction(action, timestamp: event.timestamp)
                syncVisualFeedback()
            }
            return
        default:
            break
        }

        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch chars {
        case "1":
            document.activeTool = .pen
            if isSnipSelectionMode { onSnipModeCancelled?() }
            onDocumentChanged?()
            needsDisplay = true
        case "2", "e":
            document.activeTool = .eraser
            if isSnipSelectionMode { onSnipModeCancelled?() }
            onDocumentChanged?()
            needsDisplay = true
        case "p":
            if flags.contains(.shift) {
                onRequestRestoreLastPin?()
            } else {
                onRequestToggleSnipMode?()
            }
        case "[":
            document.adjustStrokeWidth(delta: -0.8)
            onDocumentChanged?()
            needsDisplay = true
        case "]":
            document.adjustStrokeWidth(delta: 0.8)
            onDocumentChanged?()
            needsDisplay = true
        case "s":
            document.followScrollEnabled.toggle()
            onDocumentChanged?()
            needsDisplay = true
        case "t":
            onRequestToggleToolbar?()
        case "k":
            document.clearAll()
            onDocumentChanged?()
            refreshCanvas()
        default:
            break
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { // Space released
            let action = inkFSM.handleSpaceKeyUp()
            applyInkAction(action, timestamp: CACurrentMediaTime())
            syncVisualFeedback()
        }
    }

    // MARK: - CoreGraphics Drawing (120fps)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let now = CACurrentMediaTime()

        // 1. Optional Frosted Dot-Grid Scratchpad Backdrop
        if document.backdropMode == .frostedPaper {
            drawFrostedDotGridBackdrop(in: ctx, isDark: isDark)
        }

        // 2. Subtle screen-edge status hairline (hidden during Ask-Hiyori capture)
        if !suppressChromeForCapture {
            drawScreenEdgeIndicator(in: ctx, isDark: isDark)
        }

        // 3. Render committed & active strokes translated by the virtual scroll offset
        let offset = document.viewportOffset
        ctx.saveGState()
        ctx.translateBy(x: offset.x, y: offset.y)
        for stroke in document.visibleStrokes(at: now) {
            let fadeAlpha = stroke.opacity(at: now)
            guard fadeAlpha > 0.002 else { continue }
            let shiftedBox = stroke.boundingBox.offsetBy(dx: offset.x, dy: offset.y)
            guard shiftedBox.intersects(bounds) else { continue }
            drawStroke(stroke, fadeAlpha: fadeAlpha, isDark: isDark, in: ctx)
        }
        ctx.restoreGState()

        // 4. Snip-to-Pin marquee overlay OR live minimal pen-tip cursor indicator
        if !suppressChromeForCapture {
            if isSnipSelectionMode {
                drawSnipMarqueeOverlay(in: ctx)
            } else if !document.isPassThrough, let cursorLocation {
                drawCursorIndicator(at: cursorLocation, isDark: isDark, in: ctx)
            }
        }
    }

    private func drawSnipMarqueeOverlay(in ctx: CGContext) {
        ctx.saveGState()
        let activeRect = currentSnipRect()

        // Dim outside the marquee with even-odd fill so selected background + ink stays 100% vivid.
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        if let activeRect, activeRect.width >= 2, activeRect.height >= 2 {
            maskPath.addRoundedRect(in: activeRect, cornerWidth: 8, cornerHeight: 8)
        }
        ctx.addPath(maskPath)
        ctx.setFillColor(NSColor(calibratedRed: 0.04, green: 0.03, blue: 0.09, alpha: 0.28).cgColor)
        ctx.fillPath(using: .evenOdd)

        if let rect = activeRect, rect.width >= 2, rect.height >= 2 {
            // Crisp luminous lavender-white selection frame
            let borderPath = CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil)
            ctx.addPath(borderPath)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.84, green: 0.72, blue: 1.0, alpha: 0.96).cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokePath()

            // Live dimension badge (W × H)
            let label = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: label, attributes: attrs)
            let textSize = attrStr.size()
            let badgeW = textSize.width + 14
            let badgeH = textSize.height + 6
            let badgeX = min(max(rect.minX, 8), bounds.width - badgeW - 8)
            let badgeY = (rect.maxY + 8 + badgeH < bounds.height) ? (rect.maxY + 8) : max(8, rect.minY - badgeH - 8)
            let badgeRect = CGRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)

            let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: badgeH * 0.5, cornerHeight: badgeH * 0.5, transform: nil)
            ctx.addPath(badgePath)
            ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.07, blue: 0.20, alpha: 0.84).cgColor)
            ctx.fillPath()

            NSGraphicsContext.saveGraphicsState()
            attrStr.draw(at: NSPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 3))
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.restoreGState()
    }

    private func currentSnipRect() -> CGRect? {
        guard let a = snipAnchorPoint, let b = snipCurrentPoint else { return nil }
        return CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        ).standardized
    }

    private func drawFrostedDotGridBackdrop(in ctx: CGContext, isDark: Bool) {
        ctx.saveGState()
        if isDark {
            ctx.setFillColor(NSColor(calibratedRed: 0.07, green: 0.05, blue: 0.13, alpha: 0.62).cgColor)
        } else {
            ctx.setFillColor(NSColor(calibratedRed: 0.97, green: 0.96, blue: 1.00, alpha: 0.74).cgColor)
        }
        ctx.fill(bounds)

        // Subtle 24pt Muji-style dot grid that scrolls smoothly in lockstep with ink offset
        let spacing: CGFloat = 24
        let dotRadius: CGFloat = 1.05
        let dotColor = isDark
            ? NSColor(calibratedRed: 0.80, green: 0.72, blue: 1.0, alpha: 0.14).cgColor
            : NSColor(calibratedRed: 0.35, green: 0.25, blue: 0.65, alpha: 0.14).cgColor
        ctx.setFillColor(dotColor)

        let phaseX = document.viewportOffset.x.truncatingRemainder(dividingBy: spacing)
        let phaseY = document.viewportOffset.y.truncatingRemainder(dividingBy: spacing)
        let startX = phaseX >= 0 ? phaseX : phaseX + spacing
        let startY = phaseY >= 0 ? phaseY : phaseY + spacing

        var y: CGFloat = startY
        while y < bounds.height {
            var x: CGFloat = startX
            while x < bounds.width {
                ctx.fillEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                x += spacing
            }
            y += spacing
        }
        ctx.restoreGState()
    }

    private func drawScreenEdgeIndicator(in ctx: CGContext, isDark: Bool) {
        // When pen/eraser is deselected (free window-switching mode), hide the edge border
        // completely so switching apps feels unobstructed while strokes remain visible.
        guard !document.isPassThrough else { return }
        ctx.saveGState()
        let insetRect = bounds.insetBy(dx: 2.0, dy: 2.0)
        let alpha: CGFloat = inkFSM.isInking ? 0.52 : (isDark ? 0.32 : 0.38)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.70, green: 0.52, blue: 1.0, alpha: alpha).cgColor)
        ctx.setLineWidth(inkFSM.isInking ? 2.2 : 1.5)
        ctx.stroke(insetRect)
        ctx.restoreGState()
    }

    private func drawStroke(_ stroke: CanvasStroke, fadeAlpha: Double, isDark: Bool, in ctx: CGContext) {
        guard !stroke.points.isEmpty else { return }
        let rgb = stroke.color.rgba(isDarkAppearance: isDark)

        ctx.saveGState()
        switch stroke.tool {
        case .pen:
            let nsColor = NSColor(
                calibratedRed: rgb.r,
                green: rgb.g,
                blue: rgb.b,
                alpha: fadeAlpha
            )
            if stroke.isFading {
                ctx.setShadow(
                    offset: .zero,
                    blur: 6.0,
                    color: nsColor.withAlphaComponent(fadeAlpha * 0.65).cgColor
                )
            }
            if stroke.isStraightLine, let first = stroke.points.first, let last = stroke.points.last {
                ctx.setStrokeColor(nsColor.cgColor)
                ctx.setLineWidth(CGFloat(stroke.baseWidth))
                ctx.setLineCap(.round)
                ctx.move(to: first.cgPoint)
                ctx.addLine(to: last.cgPoint)
                ctx.strokePath()
            } else {
                let polygon = CanvasStrokeGeometry.inkOutlinePolygon(
                    points: stroke.points,
                    baseSize: stroke.baseWidth
                )
                let path = CanvasStrokeGeometry.smoothClosedPath(from: polygon)
                ctx.setFillColor(nsColor.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }

        case .highlighter:
            let nsColor = NSColor(
                calibratedRed: rgb.r,
                green: rgb.g,
                blue: rgb.b,
                alpha: 0.34 * fadeAlpha
            )
            let path = stroke.isStraightLine && stroke.points.count >= 2
                ? straightPath(from: stroke.points.first!.cgPoint, to: stroke.points.last!.cgPoint)
                : CanvasStrokeGeometry.smoothOpenPath(from: stroke.points)
            ctx.setStrokeColor(nsColor.cgColor)
            ctx.setLineWidth(CGFloat(stroke.baseWidth))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()

        case .arrow:
            guard let first = stroke.points.first, let last = stroke.points.last else { break }
            let nsColor = NSColor(
                calibratedRed: rgb.r,
                green: rgb.g,
                blue: rgb.b,
                alpha: fadeAlpha
            )
            if stroke.isFading {
                ctx.setShadow(
                    offset: .zero,
                    blur: 6.0,
                    color: nsColor.withAlphaComponent(fadeAlpha * 0.65).cgColor
                )
            }
            ctx.setStrokeColor(nsColor.cgColor)
            ctx.setLineWidth(CGFloat(stroke.baseWidth))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.move(to: first.cgPoint)
            ctx.addLine(to: last.cgPoint)
            if let wings = CanvasStrokeGeometry.arrowHeadWings(
                from: first.cgPoint,
                to: last.cgPoint,
                strokeWidth: stroke.baseWidth
            ) {
                ctx.move(to: wings.left)
                ctx.addLine(to: last.cgPoint)
                ctx.addLine(to: wings.right)
            }
            ctx.strokePath()

        case .eraser:
            break
        }
        ctx.restoreGState()
    }

    private func drawCursorIndicator(at point: CGPoint, isDark: Bool, in ctx: CGContext) {
        ctx.saveGState()
        let visual = inkFSM.visualState

        if document.activeTool == .eraser {
            let r: CGFloat = 11.0
            ctx.setStrokeColor(
                (isDark ? NSColor.white : NSColor.black).withAlphaComponent(visual == .inking ? 0.85 : 0.55).cgColor
            )
            ctx.setLineWidth(1.4)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.strokeEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
            return
        }

        let rgb = document.activeColor.rgba(isDarkAppearance: isDark)
        let color = NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0.96)
        let baseR = max(CGFloat(document.currentToolWidth) * 0.5, 3.6)

        // Armed-for-double-tap halo gives subtle instant confirmation on tap #1 lift
        if visual == .armedForDoubleTap {
            let haloR = baseR + 7.5
            ctx.setStrokeColor(color.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: CGRect(x: point.x - haloR, y: point.y - haloR, width: haloR * 2, height: haloR * 2))
        }

        if visual == .inking {
            ctx.setFillColor(color.cgColor)
            let dotR = max(baseR * 0.65, 2.2)
            ctx.fillEllipse(in: CGRect(x: point.x - dotR, y: point.y - dotR, width: dotR * 2, height: dotR * 2))
        } else {
            // Crisp dark/light contrast outer halo + color ring + tiny precision center nib
            ctx.setStrokeColor((isDark ? NSColor.black : NSColor.white).withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: CGRect(x: point.x - baseR, y: point.y - baseR, width: baseR * 2, height: baseR * 2))

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: point.x - baseR, y: point.y - baseR, width: baseR * 2, height: baseR * 2))

            let nibR: CGFloat = 1.6
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: point.x - nibR, y: point.y - nibR, width: nibR * 2, height: nibR * 2))
        }
        ctx.restoreGState()
    }

    // MARK: - Internal Helpers

    private func applyInkAction(_ action: TrackpadInkAction, timestamp: Double) {
        if isSnipSelectionMode {
            switch action {
            case .none:
                break
            case .beginStroke(let pt, _):
                snipAnchorPoint = pt
                snipCurrentPoint = pt
                onInkingActivityChanged?(true)
                needsDisplay = true
            case .extendStroke(let pt, _):
                if snipAnchorPoint == nil { snipAnchorPoint = pt }
                snipCurrentPoint = pt
                needsDisplay = true
            case .endStroke:
                let rect = currentSnipRect()
                snipAnchorPoint = nil
                snipCurrentPoint = nil
                onInkingActivityChanged?(false)
                needsDisplay = true
                if let rect, rect.width >= 20, rect.height >= 20 {
                    onSnipRectCompleted?(rect)
                }
            case .cancelStroke:
                snipAnchorPoint = nil
                snipCurrentPoint = nil
                onInkingActivityChanged?(false)
                needsDisplay = true
            }
            return
        }

        switch action {
        case .none:
            break
        case .beginStroke(let pt, let pressure):
            document.beginStroke(at: pt, timestamp: timestamp, pressure: pressure, straightLine: isShiftHeld)
            onInkingActivityChanged?(true)
            onDocumentChanged?()
            updateFadeDisplayLink()
            needsDisplay = true
        case .extendStroke(let pt, let pressure):
            document.extendStroke(to: pt, timestamp: timestamp, pressure: pressure, straightLine: isShiftHeld)
            if document.activeTool == .eraser {
                onDocumentChanged?()
            }
            needsDisplay = true
        case .endStroke:
            // Use wall-clock media time for laser-fade aging while flushing final cursor location.
            document.endStroke(at: cursorLocation, timestamp: CACurrentMediaTime())
            onInkingActivityChanged?(false)
            onDocumentChanged?()
            updateFadeDisplayLink()
            needsDisplay = true
        case .cancelStroke:
            document.cancelActiveStroke()
            onInkingActivityChanged?(false)
            onDocumentChanged?()
            needsDisplay = true
        }
    }

    private func syncVisualFeedback() {
        onVisualStateChanged?(inkFSM.visualState)
        needsDisplay = true
    }

    private func currentCursorPoint() -> CGPoint {
        guard let window else { return cursorLocation ?? .zero }
        let screenPoint = NSEvent.mouseLocation
        let winPoint = window.convertPoint(fromScreen: screenPoint)
        return convert(winPoint, from: nil)
    }

    private func straightPath(from a: CGPoint, to b: CGPoint) -> CGPath {
        let p = CGMutablePath()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private func updateFadeDisplayLink() {
        let now = CACurrentMediaTime()
        let hasFading = document.pruneExpiredFadeStrokes(at: now)
        if hasFading {
            if fadeDisplayLink == nil, let hostScreen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first {
                let link = hostScreen.displayLink(target: self, selector: #selector(handleFadeTick(_:)))
                link.add(to: .main, forMode: .common)
                fadeDisplayLink = link
            }
        } else {
            stopDisplayLink()
        }
    }

    @objc private func handleFadeTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let stillFading = document.pruneExpiredFadeStrokes(at: now)
        needsDisplay = true
        if !stillFading {
            stopDisplayLink()
            onDocumentChanged?()
        }
    }
}
