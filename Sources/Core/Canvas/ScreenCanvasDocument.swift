import CoreGraphics
import Foundation

/// Pure in-memory canvas document managing strokes, text annotations, unified undo/redo history,
/// whole-item erasing, laser auto-fade pruning, vertical follow-scroll, and tool/palette settings.
public final class ScreenCanvasDocument {
    private struct Snapshot {
        let strokes: [CanvasStroke]
        let textItems: [CanvasTextItem]
    }

    public var strokes: [CanvasStroke] = []
    public var textItems: [CanvasTextItem] = []
    public var activeStroke: CanvasStroke?
    public var activeTool: CanvasTool = .pen
    public var activeColor: CanvasColorPreset = .amethyst
    public var penWidth: Double = 3.6
    public var textFontSize: Double = 20.0
    public var highlighterWidth: Double = 18.0
    public var backdropMode: CanvasBackdropMode = .clear
    public var laserFadeEnabled: Bool = false
    public var followScrollEnabled: Bool = true
    public var isPassThrough: Bool = false
    /// Cumulative translation from document space into current screen view space
    /// (`viewPoint = docPoint + viewportOffset`). Positive `y` shifts annotations upward.
    public var viewportOffset: CGPoint = .zero

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let maxUndoDepth: Int = 50
    private var erasedInCurrentSweep = false

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var currentToolWidth: Double {
        switch activeTool {
        case .highlighter: return highlighterWidth
        case .pen, .arrow: return penWidth
        case .text: return textFontSize
        case .eraser: return 18.0
        }
    }

    public func adjustStrokeWidth(delta: Double) {
        switch activeTool {
        case .highlighter:
            highlighterWidth = min(max(highlighterWidth + delta * 3.0, 10.0), 42.0)
        case .text:
            textFontSize = min(max(textFontSize + (delta >= 0 ? 2.0 : -2.0), 13.0), 44.0)
        case .pen, .arrow, .eraser:
            penWidth = min(max(penWidth + delta, 1.8), 16.0)
        }
    }

    public func viewToDocument(_ viewPoint: CGPoint) -> CGPoint {
        CGPoint(x: viewPoint.x - viewportOffset.x, y: viewPoint.y - viewportOffset.y)
    }

    public func documentToView(_ docPoint: CGPoint) -> CGPoint {
        CGPoint(x: docPoint.x + viewportOffset.x, y: docPoint.y + viewportOffset.y)
    }

    /// Translates the virtual annotation layer vertically in lockstep with macOS AppKit `NSEvent`
    /// scroll deltas. Horizontal drift is intentionally ignored so reading PDFs/webpages never
    /// nudges margin annotations sideways when two fingers swipe at a slight angle.
    public func applyScrollDelta(scrollingDeltaX dx: Double, scrollingDeltaY dy: Double) {
        guard followScrollEnabled else { return }
        if abs(dx) > abs(dy) * 1.8 && abs(dy) < 2.5 {
            return
        }
        viewportOffset.y -= dy
    }

    public func resetScrollOffset() {
        viewportOffset = .zero
    }

    // MARK: - Strokes

    public func beginStroke(at viewPoint: CGPoint, timestamp: Double, pressure: Double? = nil, straightLine: Bool = false) {
        let docPoint = viewToDocument(viewPoint)
        if activeTool == .eraser {
            erasedInCurrentSweep = false
            eraseItems(atDocumentPoint: docPoint)
            return
        }
        guard activeTool != .text else { return }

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
            eraseItems(atDocumentPoint: docPoint)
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

    // MARK: - Text Annotations

    @discardableResult
    public func addTextItem(
        text: String,
        atViewTopLeft viewTopLeft: CGPoint,
        color: CanvasColorPreset? = nil,
        fontSize: Double? = nil,
        measuredSize: CGSize,
        timestamp: Double
    ) -> CanvasTextItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let item = CanvasTextItem(
            origin: viewToDocument(viewTopLeft),
            text: text.trimmingCharacters(in: .newlines),
            color: color ?? activeColor,
            fontSize: fontSize ?? textFontSize,
            measuredSize: measuredSize,
            createdAt: timestamp
        )
        pushUndoSnapshot()
        textItems.append(item)
        return item
    }

    public func updateTextItem(
        id: UUID,
        text: String,
        color: CanvasColorPreset,
        fontSize: Double,
        measuredSize: CGSize
    ) {
        guard let idx = textItems.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            pushUndoSnapshot()
            textItems.remove(at: idx)
            return
        }
        let cleaned = text.trimmingCharacters(in: .newlines)
        let existing = textItems[idx]
        guard existing.text != cleaned
            || existing.color != color
            || abs(existing.fontSize - fontSize) > 0.05
            || existing.measuredSize != measuredSize else {
            return
        }
        pushUndoSnapshot()
        textItems[idx].text = cleaned
        textItems[idx].color = color
        textItems[idx].fontSize = fontSize
        textItems[idx].measuredSize = measuredSize
    }

    public func beginMovingTextItem() {
        pushUndoSnapshot()
    }

    public func moveTextItem(id: UUID, byDelta delta: CGSize) {
        guard let idx = textItems.firstIndex(where: { $0.id == id }) else { return }
        textItems[idx].origin.x += delta.width
        textItems[idx].origin.y += delta.height
    }

    public func hitTestTextItem(at viewPoint: CGPoint, tolerance: CGFloat = 6.0) -> CanvasTextItem? {
        let docPoint = viewToDocument(viewPoint)
        for item in textItems.reversed() {
            if item.boundingBox.insetBy(dx: -tolerance, dy: -tolerance).contains(docPoint) {
                return item
            }
        }
        return nil
    }

    // MARK: - Whole-Item Erasing, Undo/Redo & Visibility

    @discardableResult
    public func eraseStrokes(at viewPoint: CGPoint) -> Bool {
        eraseItems(atDocumentPoint: viewToDocument(viewPoint))
    }

    @discardableResult
    private func eraseItems(atDocumentPoint docPoint: CGPoint) -> Bool {
        let hitStrokeIndices = strokes.indices.filter { idx in
            CanvasStrokeGeometry.hitTest(stroke: strokes[idx], at: docPoint)
        }
        let hitTextIndices = textItems.indices.filter { idx in
            textItems[idx].boundingBox.insetBy(dx: -6, dy: -6).contains(docPoint)
        }
        guard !hitStrokeIndices.isEmpty || !hitTextIndices.isEmpty else { return false }
        if !erasedInCurrentSweep {
            pushUndoSnapshot()
            erasedInCurrentSweep = true
        }
        for idx in hitStrokeIndices.reversed() {
            strokes.remove(at: idx)
        }
        for idx in hitTextIndices.reversed() {
            textItems.remove(at: idx)
        }
        return true
    }

    public func undo() {
        cancelActiveStroke()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(Snapshot(strokes: strokes, textItems: textItems))
        strokes = previous.strokes
        textItems = previous.textItems
    }

    public func redo() {
        cancelActiveStroke()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(strokes: strokes, textItems: textItems))
        strokes = next.strokes
        textItems = next.textItems
    }

    public func clearAll() {
        cancelActiveStroke()
        viewportOffset = .zero
        guard !strokes.isEmpty || !textItems.isEmpty else { return }
        pushUndoSnapshot()
        strokes.removeAll()
        textItems.removeAll()
    }

    public func resetForFreshSession() {
        cancelActiveStroke()
        strokes.removeAll()
        textItems.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        viewportOffset = .zero
        isPassThrough = false
    }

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

    public func onScreenTextRectsInViewCoordinates(viewBounds: CGRect) -> [CGRect] {
        textItems.compactMap { item in
            let shifted = item.boundingBox.offsetBy(dx: viewportOffset.x, dy: viewportOffset.y)
            return shifted.intersects(viewBounds) ? shifted : nil
        }
    }

    public func hasVisibleInk(at now: Double) -> Bool {
        !visibleStrokes(at: now).isEmpty || !textItems.isEmpty
    }

    private func pushUndoSnapshot() {
        undoStack.append(Snapshot(strokes: strokes, textItems: textItems))
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }
}
