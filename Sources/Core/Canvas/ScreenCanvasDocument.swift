import CoreGraphics
import Foundation

/// Pure in-memory canvas document managing strokes, undo/redo history, whole-stroke erasing,
/// laser auto-fade pruning, and tool/palette settings.
public final class ScreenCanvasDocument {
    public var strokes: [CanvasStroke] = []
    public var activeStroke: CanvasStroke?
    public var activeTool: CanvasTool = .pen
    public var activeColor: CanvasColorPreset = .amethyst
    public var penWidth: Double = 3.6
    public var highlighterWidth: Double = 18.0
    public var backdropMode: CanvasBackdropMode = .clear
    public var laserFadeEnabled: Bool = false
    public var followScrollEnabled: Bool = true
    public var isPassThrough: Bool = false
    /// Cumulative translation from document space into current screen view space
    /// (`viewPoint = docPoint + viewportOffset`). Positive `y` shifts ink upward.
    public var viewportOffset: CGPoint = .zero

    private var undoStack: [[CanvasStroke]] = []
    private var redoStack: [[CanvasStroke]] = []
    private let maxUndoDepth: Int = 50
    private var erasedInCurrentSweep = false

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var currentToolWidth: Double {
        switch activeTool {
        case .highlighter: return highlighterWidth
        case .pen, .arrow: return penWidth
        case .eraser: return 18.0
        }
    }

    public func adjustStrokeWidth(delta: Double) {
        if activeTool == .highlighter {
            highlighterWidth = min(max(highlighterWidth + delta * 3.0, 10.0), 42.0)
        } else {
            penWidth = min(max(penWidth + delta, 1.8), 16.0)
        }
    }

    public func viewToDocument(_ viewPoint: CGPoint) -> CGPoint {
        CGPoint(x: viewPoint.x - viewportOffset.x, y: viewPoint.y - viewportOffset.y)
    }

    public func documentToView(_ docPoint: CGPoint) -> CGPoint {
        CGPoint(x: docPoint.x + viewportOffset.x, y: docPoint.y + viewportOffset.y)
    }

    /// Translates the virtual ink layer vertically in lockstep with macOS AppKit `NSEvent`
    /// scroll deltas. Horizontal drift is intentionally ignored so reading PDFs/webpages never
    /// nudges margin annotations sideways when two fingers swipe at a slight angle.
    public func applyScrollDelta(scrollingDeltaX dx: Double, scrollingDeltaY dy: Double) {
        guard followScrollEnabled else { return }
        // Ignore predominantly horizontal back/forward swipes so they never cause vertical jitter.
        if abs(dx) > abs(dy) * 1.8 && abs(dy) < 2.5 {
            return
        }
        viewportOffset.y -= dy
    }

    public func resetScrollOffset() {
        viewportOffset = .zero
    }

    public func beginStroke(at viewPoint: CGPoint, timestamp: Double, pressure: Double? = nil, straightLine: Bool = false) {
        let docPoint = viewToDocument(viewPoint)
        if activeTool == .eraser {
            erasedInCurrentSweep = false
            eraseStrokes(atDocumentPoint: docPoint)
            return
        }

        let sample = CanvasPoint(x: Double(docPoint.x), y: Double(docPoint.y), timestamp: timestamp, pressure: pressure)
        activeStroke = CanvasStroke(
            tool: activeTool,
            color: activeColor,
            baseWidth: currentToolWidth,
            points: [sample],
            isStraightLine: straightLine || activeTool == .arrow,
            isFading: laserFadeEnabled,
            createdAt: timestamp
        )
    }

    public func extendStroke(to viewPoint: CGPoint, timestamp: Double, pressure: Double? = nil, straightLine: Bool = false) {
        let docPoint = viewToDocument(viewPoint)
        if activeTool == .eraser {
            eraseStrokes(atDocumentPoint: docPoint)
            return
        }
        guard var current = activeStroke else { return }
        let raw = CanvasPoint(x: Double(docPoint.x), y: Double(docPoint.y), timestamp: timestamp, pressure: pressure)

        if straightLine || current.tool == .arrow {
            current.isStraightLine = true
            if current.points.count <= 1 {
                current.points.append(raw)
            } else {
                current.points[1] = raw
            }
            activeStroke = current
            return
        }

        if let prev = current.points.last {
            let dist = hypot(raw.x - prev.x, raw.y - prev.y)
            if dist < CanvasStrokeGeometry.minSampleDistance {
                return
            }
        }
        let smoothed = CanvasStrokeGeometry.smoothedPoint(raw: raw, previous: current.points.last)
        current.points.append(smoothed)
        activeStroke = current
    }

    public func endStroke(at finalViewPoint: CGPoint? = nil, timestamp: Double) {
        if activeTool == .eraser {
            erasedInCurrentSweep = false
            return
        }
        guard var finished = activeStroke else { return }
        if let finalViewPoint, !finished.isStraightLine, finished.tool != .arrow {
            let docPt = viewToDocument(finalViewPoint)
            let finalRaw = CanvasPoint(x: Double(docPt.x), y: Double(docPt.y), timestamp: timestamp)
            if let last = finished.points.last, hypot(finalRaw.x - last.x, finalRaw.y - last.y) > 0.35 {
                // Append the exact lift point so strokes never end short of the fingertip.
                finished.points.append(finalRaw)
            }
        }
        activeStroke = nil
        guard !finished.points.isEmpty else { return }
        finished.endedAt = timestamp
        pushUndoSnapshot()
        strokes.append(finished)
    }

    public func cancelActiveStroke() {
        activeStroke = nil
        erasedInCurrentSweep = false
    }

    @discardableResult
    public func eraseStrokes(at viewPoint: CGPoint) -> Bool {
        eraseStrokes(atDocumentPoint: viewToDocument(viewPoint))
    }

    @discardableResult
    private func eraseStrokes(atDocumentPoint docPoint: CGPoint) -> Bool {
        let hitIndices = strokes.indices.filter { idx in
            CanvasStrokeGeometry.hitTest(stroke: strokes[idx], at: docPoint)
        }
        guard !hitIndices.isEmpty else { return false }
        if !erasedInCurrentSweep {
            pushUndoSnapshot()
            erasedInCurrentSweep = true
        }
        for idx in hitIndices.reversed() {
            strokes.remove(at: idx)
        }
        return true
    }

    public func undo() {
        cancelActiveStroke()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(strokes)
        strokes = previous
    }

    public func redo() {
        cancelActiveStroke()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(strokes)
        strokes = next
    }

    public func clearAll() {
        cancelActiveStroke()
        viewportOffset = .zero
        guard !strokes.isEmpty else { return }
        pushUndoSnapshot()
        strokes.removeAll()
    }

    /// Resets the canvas completely (used on ephemeral exit when auto-clear is enabled).
    public func resetForFreshSession() {
        cancelActiveStroke()
        strokes.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        viewportOffset = .zero
        isPassThrough = false
    }

    /// Removes laser-fade strokes whose opacity has reached `0`. Returns `true` if any strokes remain fading.
    @discardableResult
    public func pruneExpiredFadeStrokes(at now: Double) -> Bool {
        strokes.removeAll { $0.isFading && $0.opacity(at: now) <= 0.001 }
        return strokes.contains { $0.isFading } || (activeStroke?.isFading ?? false)
    }

    public func visibleStrokes(at now: Double) -> [CanvasStroke] {
        var result = strokes.filter { $0.opacity(at: now) > 0.001 }
        if let activeStroke {
            result.append(activeStroke)
        }
        return result
    }

    /// Returns strokes currently intersecting `viewBounds`, translated into screen view coordinates.
    /// Useful for "Ask Hiyori" region capture so scrolled-away strokes on earlier pages are excluded.
    public func onScreenStrokesInViewCoordinates(at now: Double, viewBounds: CGRect) -> [CanvasStroke] {
        let dx = Double(viewportOffset.x)
        let dy = Double(viewportOffset.y)
        return visibleStrokes(at: now).compactMap { stroke in
            let shiftedBox = stroke.boundingBox.offsetBy(dx: viewportOffset.x, dy: viewportOffset.y)
            guard shiftedBox.intersects(viewBounds) else { return nil }
            var translated = stroke
            translated.points = stroke.points.map {
                CanvasPoint(x: $0.x + dx, y: $0.y + dy, timestamp: $0.timestamp, pressure: $0.pressure)
            }
            return translated
        }
    }

    public func hasVisibleInk(at now: Double) -> Bool {
        !visibleStrokes(at: now).isEmpty
    }

    private func pushUndoSnapshot() {
        undoStack.append(strokes)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }
}
