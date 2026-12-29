import CoreGraphics
import Foundation

/// Pure-Swift calligraphic stroke smoothing, variable-width ink polygon builder,
/// hit-testing for whole-stroke erasing, and annotated-region capture crop calculator.
public enum CanvasStrokeGeometry {
    /// Minimum Euclidean spacing (in points) between successive sampled points.
    public static let minSampleDistance: Double = 1.2

    /// Velocity-adaptive exponential smoothing: stays glued to the fingertip during fast sweeps
    /// (minimal lag) while smoothing trackpad micro-tremor during slow, careful handwriting.
    public static func smoothedPoint(
        raw: CanvasPoint,
        previous: CanvasPoint?,
        smoothing: Double? = nil
    ) -> CanvasPoint {
        guard let previous else { return raw }
        let factor: Double
        if let explicit = smoothing {
            factor = min(max(explicit, 0.0), 0.85)
        } else {
            let dist = hypot(raw.x - previous.x, raw.y - previous.y)
            let dt = max(raw.timestamp - previous.timestamp, 1.0 / 240.0)
            let speed = dist / dt // pts/sec
            // Slow writing (< 140 pt/s): 0.42 silky smoothing; fast strokes (> 900 pt/s): 0.14 zero-lag tracking.
            let t = min(max((speed - 140.0) / 760.0, 0.0), 1.0)
            factor = 0.42 - t * 0.28
        }
        let alpha = 1.0 - factor
        return CanvasPoint(
            x: previous.x + (raw.x - previous.x) * alpha,
            y: previous.y + (raw.y - previous.y) * alpha,
            timestamp: raw.timestamp,
            pressure: raw.pressure ?? previous.pressure
        )
    }

    /// Computes a twist-free closed calligraphic outline polygon (inspired by `perfect-freehand`)
    /// with consistent clockwise contour winding and smooth velocity-tapered ink width.
    public static func inkOutlinePolygon(
        points: [CanvasPoint],
        baseSize: Double,
        thinning: Double = 0.26
    ) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let clampedBase = max(baseSize, 1.5)

        if points.count == 1 {
            return circlePolygon(center: points[0].cgPoint, radius: clampedBase * 0.5, segments: 12)
        }

        // Compute per-point smoothed radii using hardware pressure if provided, otherwise velocity.
        var radii: [Double] = []
        radii.reserveCapacity(points.count)
        var runningPressure: Double = 0.62

        for i in 0..<points.count {
            let p = points[i]
            let targetPressure: Double
            if let hw = p.pressure, hw > 0.01 {
                targetPressure = min(max(hw, 0.22), 1.0)
            } else if i == 0 {
                targetPressure = 0.62
            } else {
                let prev = points[i - 1]
                let dist = hypot(p.x - prev.x, p.y - prev.y)
                let dt = max(p.timestamp - prev.timestamp, 1.0 / 240.0)
                let speed = dist / dt
                let normSpeed = min(max((speed - 160.0) / 1600.0, 0.0), 1.0)
                targetPressure = 0.90 - normSpeed * 0.48
            }
            runningPressure = runningPressure * 0.72 + targetPressure * 0.28
            let scale = 1.0 - thinning * (1.0 - runningPressure)
            radii.append(max(0.75, clampedBase * 0.5 * scale))
        }

        // Subtle 3-tap radius smoothing eliminates any width ripple across uneven trackpad intervals.
        let total = points.count
        if total >= 3 {
            var smoothedRadii = radii
            for i in 1..<(total - 1) {
                smoothedRadii[i] = radii[i - 1] * 0.25 + radii[i] * 0.50 + radii[i + 1] * 0.25
            }
            radii = smoothedRadii
        }

        // Gentle taper on the very first and last samples so strokes feel crisp like a gel pen.
        if total >= 4 {
            radii[0] *= 0.72
            radii[1] *= 0.90
            radii[total - 2] *= 0.88
            radii[total - 1] *= 0.64
        }

        var leftSide: [CGPoint] = []
        var rightSide: [CGPoint] = []
        leftSide.reserveCapacity(total)
        rightSide.reserveCapacity(total)

        var lastNormal = CGPoint(x: 0, y: 1)

        for i in 0..<total {
            let curr = points[i]
            let prev = points[max(0, i - 1)]
            let next = points[min(total - 1, i + 1)]
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = hypot(dx, dy)
            let normal: CGPoint
            if len > 1e-4 {
                // +90 deg CCW from forward tangent = left side of stroke
                normal = CGPoint(x: -dy / len, y: dx / len)
                lastNormal = normal
            } else {
                normal = lastNormal
            }

            let r = radii[i]
            leftSide.append(CGPoint(x: curr.x + Double(normal.x) * r, y: curr.y + Double(normal.y) * r))
            rightSide.append(CGPoint(x: curr.x - Double(normal.x) * r, y: curr.y - Double(normal.y) * r))
        }

        // Consistent clockwise contour winding (zero twist / zero end-cap bowtie):
        // 1. startCap: rightSide[0] (-pi/2) -> back (-pi) -> leftSide[0] (+pi/2)
        // 2. leftSide: 0 -> total-1
        // 3. endCap:   leftSide[last] (+pi/2) -> forward (0) -> rightSide[last] (-pi/2)
        // 4. rightSide reversed: total-1 -> 0
        var outline: [CGPoint] = []
        outline.reserveCapacity(total * 2 + 12)

        if let first = points.first, let last = points.last {
            let startFwd = normalizedDirection(from: first.cgPoint, to: points[min(1, total - 1)].cgPoint)
            let startAngle = atan2(Double(startFwd.y), Double(startFwd.x))
            let startCap = arcPoints(
                center: first.cgPoint,
                fromAngle: startAngle - .pi * 0.5,
                toAngle: startAngle - .pi * 1.5,
                radius: radii[0],
                steps: 5
            )
            outline.append(contentsOf: startCap)
            outline.append(contentsOf: leftSide)

            let endFwd = normalizedDirection(from: points[max(0, total - 2)].cgPoint, to: last.cgPoint)
            let endAngle = atan2(Double(endFwd.y), Double(endFwd.x))
            let endCap = arcPoints(
                center: last.cgPoint,
                fromAngle: endAngle + .pi * 0.5,
                toAngle: endAngle - .pi * 0.5,
                radius: radii[total - 1],
                steps: 5
            )
            outline.append(contentsOf: endCap)
            outline.append(contentsOf: rightSide.reversed())
        }

        return outline
    }

    /// Builds a smooth `CGPath` from a closed polygon using quadratic midpoint averaging.
    public static func smoothClosedPath(from polygon: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard polygon.count >= 3 else { return path }

        let last = polygon[polygon.count - 1]
        let first = polygon[0]
        let startMid = CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5)
        path.move(to: startMid)

        for i in 0..<polygon.count {
            let curr = polygon[i]
            let next = polygon[(i + 1) % polygon.count]
            let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: curr)
        }
        path.closeSubpath()
        return path
    }

    /// Builds a smooth open `CGPath` for uniform-width tools such as highlighter strokes.
    public static func smoothOpenPath(from points: [CanvasPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first.cgPoint)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.1, y: first.y + 0.1))
            return path
        }
        if points.count == 2 {
            path.addLine(to: points[1].cgPoint)
            return path
        }
        for i in 1..<(points.count - 1) {
            let curr = points[i].cgPoint
            let next = points[i + 1].cgPoint
            let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: curr)
        }
        if let last = points.last {
            path.addLine(to: last.cgPoint)
        }
        return path
    }

    /// Computes crisp open-chevron arrowhead wing endpoints for a directed segment `start -> end`.
    public static func arrowHeadWings(
        from start: CGPoint,
        to end: CGPoint,
        strokeWidth: Double
    ) -> (left: CGPoint, right: CGPoint)? {
        let dx = Double(end.x - start.x)
        let dy = Double(end.y - start.y)
        let len = hypot(dx, dy)
        guard len > 4.0 else { return nil }
        let angle = atan2(dy, dx)
        let headLength = min(max(strokeWidth * 3.8, 12.0), len * 0.45)
        let spread: Double = .pi / 6.2 // ~29 degrees each side
        let left = CGPoint(
            x: Double(end.x) - headLength * cos(angle - spread),
            y: Double(end.y) - headLength * sin(angle - spread)
        )
        let right = CGPoint(
            x: Double(end.x) - headLength * cos(angle + spread),
            y: Double(end.y) - headLength * sin(angle + spread)
        )
        return (left, right)
    }

    /// Returns `true` when `point` falls within `tolerance` of any segment in `stroke`.
    public static func hitTest(stroke: CanvasStroke, at point: CGPoint, extraTolerance: Double = 10.0) -> Bool {
        guard !stroke.points.isEmpty else { return false }
        let threshold = max(stroke.baseWidth * 0.75 + extraTolerance, 12.0)
        if !stroke.boundingBox.insetBy(dx: -threshold, dy: -threshold).contains(point) {
            return false
        }
        if stroke.points.count == 1 {
            let p = stroke.points[0]
            return hypot(Double(point.x) - p.x, Double(point.y) - p.y) <= threshold
        }
        if stroke.isStraightLine || stroke.tool == .arrow,
           let first = stroke.points.first,
           let last = stroke.points.last {
            return distanceFromPoint(point, toSegmentStart: first.cgPoint, end: last.cgPoint) <= threshold
        }
        for i in 0..<(stroke.points.count - 1) {
            let d = distanceFromPoint(
                point,
                toSegmentStart: stroke.points[i].cgPoint,
                end: stroke.points[i + 1].cgPoint
            )
            if d <= threshold { return true }
        }
        return false
    }

    /// Computes a generous capture rectangle (in view/screen coordinates) wrapping all visible
    /// strokes so "Ask Hiyori" captures both the user's ink and surrounding reading context.
    public static func captureRegion(
        for strokes: [CanvasStroke],
        additionalRects: [CGRect] = [],
        within bounds: CGRect,
        padding: Double = 84.0,
        minWidth: Double = 280.0,
        minHeight: Double = 180.0
    ) -> CGRect? {
        var rects: [CGRect] = strokes.filter { !$0.points.isEmpty }.map(\.boundingBox)
        rects.append(contentsOf: additionalRects.filter { !$0.isEmpty && !$0.isNull })
        guard let first = rects.first else { return nil }
        var union = first
        for r in rects.dropFirst() {
            union = union.union(r)
        }
        // Add proportional + fixed breathing room around the circled region.
        let padX = max(padding, Double(union.width) * 0.14)
        let padY = max(padding, Double(union.height) * 0.14)
        var expanded = union.insetBy(dx: -padX, dy: -padY)

        // Ensure minimum readable context dimensions while keeping centered on the ink.
        if Double(expanded.width) < minWidth {
            let delta = (minWidth - Double(expanded.width)) * 0.5
            expanded = expanded.insetBy(dx: -delta, dy: 0)
        }
        if Double(expanded.height) < minHeight {
            let delta = (minHeight - Double(expanded.height)) * 0.5
            expanded = expanded.insetBy(dx: 0, dy: -delta)
        }

        // Shift cleanly inside screen bounds before clamping so edge annotations keep full readable size.
        if expanded.width <= bounds.width {
            if expanded.minX < bounds.minX { expanded.origin.x = bounds.minX }
            if expanded.maxX > bounds.maxX { expanded.origin.x = bounds.maxX - expanded.width }
        }
        if expanded.height <= bounds.height {
            if expanded.minY < bounds.minY { expanded.origin.y = bounds.minY }
            if expanded.maxY > bounds.maxY { expanded.origin.y = bounds.maxY - expanded.height }
        }

        let clamped = expanded.intersection(bounds)
        guard !clamped.isNull, clamped.width >= 16, clamped.height >= 16 else {
            return bounds
        }
        return clamped.integral
    }

    // MARK: - Private Helpers

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> Double {
        let abx = Double(b.x - a.x)
        let aby = Double(b.y - a.y)
        let apx = Double(p.x - a.x)
        let apy = Double(p.y - a.y)
        let lenSq = abx * abx + aby * aby
        guard lenSq > 1e-6 else { return hypot(apx, apy) }
        let t = min(max((apx * abx + apy * aby) / lenSq, 0.0), 1.0)
        let projX = Double(a.x) + abx * t
        let projY = Double(a.y) + aby * t
        return hypot(Double(p.x) - projX, Double(p.y) - projY)
    }

    private static func normalizedDirection(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = Double(b.x - a.x)
        let dy = Double(b.y - a.y)
        let len = hypot(dx, dy)
        guard len > 1e-4 else { return CGPoint(x: 1, y: 0) }
        return CGPoint(x: dx / len, y: dy / len)
    }

    private static func arcPoints(
        center: CGPoint,
        fromAngle: Double,
        toAngle: Double,
        radius: Double,
        steps: Int
    ) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for s in 0...steps {
            let frac = Double(s) / Double(steps)
            let angle = fromAngle + (toAngle - fromAngle) * frac
            pts.append(CGPoint(
                x: Double(center.x) + cos(angle) * radius,
                y: Double(center.y) + sin(angle) * radius
            ))
        }
        return pts
    }

    private static func circlePolygon(center: CGPoint, radius: Double, segments: Int) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(segments)
        for i in 0..<segments {
            let angle = (Double(i) / Double(segments)) * 2.0 * .pi
            pts.append(CGPoint(
                x: Double(center.x) + cos(angle) * radius,
                y: Double(center.y) + sin(angle) * radius
            ))
        }
        return pts
    }
}
