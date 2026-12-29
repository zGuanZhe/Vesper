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
    var inkFSM = TrackpadInkStateMachine()
    private var trackingArea: NSTrackingArea?
    var cursorLocation: CGPoint?
    var isShiftHeld: Bool = false
    var suppressChromeForCapture: Bool = false
    private var fadeDisplayLink: CADisplayLink?
    private var hasLoggedFirstTouch = false

    // Marquee selection state for Snip-to-Floating-Pin
    var isSnipSelectionMode: Bool = false {
        didSet {
            if oldValue != isSnipSelectionMode {
                if isSnipSelectionMode {
                    commitActiveTextEditor()
                }
                snipAnchorPoint = nil
                snipCurrentPoint = nil
                resetTransientInput()
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
            }
        }
    }
    var snipAnchorPoint: CGPoint?
    var snipCurrentPoint: CGPoint?

    // Inline text annotation editing & dragging state
    var activeTextEditor: CanvasInlineTextEditorView?
    var draggingTextItemID: UUID?
    private var textDragLastPoint: CGPoint?
    private var textDragMoved: Bool = false

    var isEditingText: Bool { activeTextEditor != nil }
    var editingTextItemID: UUID? { activeTextEditor?.editingItemID }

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
        } else if document.activeTool == .text {
            addCursorRect(bounds, cursor: .iBeam)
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
        draggingTextItemID = nil
        textDragLastPoint = nil
        textDragMoved = false
        onVisualStateChanged?(inkFSM.visualState)
        onInkingActivityChanged?(false)
        needsDisplay = true
    }

    func commitActiveTextEditor() {
        guard let editor = activeTextEditor else { return }
        editor.commitNow()
    }

    func syncActiveTextEditorStyle() {
        guard let editor = activeTextEditor else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        editor.updateStyle(color: document.activeColor, fontSize: document.textFontSize, isDark: isDark)
    }

    func openInlineTextEditor(atTopLeft viewTopLeft: CGPoint, existingItem: CanvasTextItem? = nil) {
        commitActiveTextEditor()

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = existingItem?.color ?? document.activeColor
        let fontSize = existingItem?.fontSize ?? document.textFontSize
        let initialText = existingItem?.text ?? ""
        let topLeft = existingItem.map { document.documentToView($0.origin) } ?? viewTopLeft

        let editor = CanvasInlineTextEditorView(
            editingItemID: existingItem?.id,
            initialText: initialText,
            topLeftInCanvas: topLeft,
            colorPreset: color,
            fontSize: fontSize,
            canvasBounds: bounds,
            isDark: isDark
        )
        editor.onFontSizeChanged = { [weak self] newSize in
            guard let self else { return }
            self.document.textFontSize = newSize
            self.onDocumentChanged?()
        }
        editor.onCommit = { [weak self, weak editor] itemID, text, committedTopLeft, committedColor, committedSize, measuredSize in
            guard let self, let editor, self.activeTextEditor === editor else { return }
            self.activeTextEditor = nil
            editor.removeFromSuperview()

            if let itemID {
                self.document.updateTextItem(
                    id: itemID,
                    text: text,
                    color: committedColor,
                    fontSize: committedSize,
                    measuredSize: measuredSize
                )
            } else {
                self.document.addTextItem(
                    text: text,
                    atViewTopLeft: committedTopLeft,
                    color: committedColor,
                    fontSize: committedSize,
                    measuredSize: measuredSize,
                    timestamp: CACurrentMediaTime()
                )
            }
            self.window?.makeFirstResponder(self)
            self.onDocumentChanged?()
            self.needsDisplay = true
        }

        activeTextEditor = editor
        addSubview(editor)
        editor.focusAndSelectEnd()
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

        // In Text tool mode, ignore single-finger tap-to-ink while still allowing 2-finger scroll pass-through.
        if document.activeTool == .text && !isSnipSelectionMode {
            if touching.count == 2 {
                commitActiveTextEditor()
                onTwoFingerTouchDetected?()
            }
            return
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
        if document.activeTool == .text && !isSnipSelectionMode { return }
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
        if document.activeTool == .text && !isSnipSelectionMode { return }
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

        if !isSnipSelectionMode && document.activeTool == .text {
            if isEditingText {
                commitActiveTextEditor()
                return
            }
            if let hit = document.hitTestTextItem(at: pt) {
                if event.clickCount >= 2 {
                    openInlineTextEditor(atTopLeft: document.documentToView(hit.origin), existingItem: hit)
                } else {
                    draggingTextItemID = hit.id
                    textDragLastPoint = pt
                    textDragMoved = false
                }
            } else {
                let topLeft = CGPoint(x: pt.x - CanvasTextStyle.horizontalInset, y: pt.y + CGFloat(document.textFontSize) * 0.65)
                openInlineTextEditor(atTopLeft: topLeft, existingItem: nil)
            }
            return
        }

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

        if !isSnipSelectionMode && document.activeTool == .text {
            if let itemID = draggingTextItemID, let last = textDragLastPoint {
                let dx = pt.x - last.x
                let dy = pt.y - last.y
                if !textDragMoved && hypot(dx, dy) >= 2.5 {
                    document.beginMovingTextItem()
                    textDragMoved = true
                }
                if textDragMoved {
                    document.moveTextItem(id: itemID, byDelta: CGSize(width: dx, height: dy))
                    textDragLastPoint = pt
                    onDocumentChanged?()
                    needsDisplay = true
                }
            }
            return
        }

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

        if !isSnipSelectionMode && document.activeTool == .text {
            if let itemID = draggingTextItemID {
                let wasDragged = textDragMoved
                draggingTextItemID = nil
                textDragLastPoint = nil
                textDragMoved = false
                if !wasDragged, let item = document.textItems.first(where: { $0.id == itemID }) {
                    openInlineTextEditor(atTopLeft: document.documentToView(item.origin), existingItem: item)
                }
            }
            return
        }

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
            if !event.isARepeat && !document.isPassThrough && (isSnipSelectionMode || document.activeTool != .text) {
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
            commitActiveTextEditor()
            document.activeTool = .pen
            if isSnipSelectionMode { onSnipModeCancelled?() }
            window?.invalidateCursorRects(for: self)
            onDocumentChanged?()
            needsDisplay = true
        case "t", "3":
            document.activeTool = .text
            if isSnipSelectionMode { onSnipModeCancelled?() }
            window?.invalidateCursorRects(for: self)
            onDocumentChanged?()
            needsDisplay = true
        case "2", "e":
            commitActiveTextEditor()
            document.activeTool = .eraser
            if isSnipSelectionMode { onSnipModeCancelled?() }
            window?.invalidateCursorRects(for: self)
            onDocumentChanged?()
            needsDisplay = true
        case "p":
            commitActiveTextEditor()
            if flags.contains(.shift) {
                onRequestRestoreLastPin?()
            } else {
                onRequestToggleSnipMode?()
            }
        case "[":
            document.adjustStrokeWidth(delta: -0.8)
            syncActiveTextEditorStyle()
            onDocumentChanged?()
            needsDisplay = true
        case "]":
            document.adjustStrokeWidth(delta: 0.8)
            syncActiveTextEditorStyle()
            onDocumentChanged?()
            needsDisplay = true
        case "s":
            document.followScrollEnabled.toggle()
            onDocumentChanged?()
            needsDisplay = true
        case "h":
            onRequestToggleToolbar?()
        case "k":
            commitActiveTextEditor()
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

    override func draw(_ dirtyRect: NSRect) {
        renderCanvas(in: dirtyRect)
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

    func straightPath(from a: CGPoint, to b: CGPoint) -> CGPath {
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
