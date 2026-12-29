import AppKit
import CoreGraphics
import VesperCore

extension ScreenCanvasView {
    // MARK: - CoreGraphics Drawing (120fps)

    func renderCanvas(in dirtyRect: NSRect) {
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

        // 3. Render committed & active strokes plus text annotations translated by the virtual scroll offset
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

        let hoveredTextID: UUID? = (!suppressChromeForCapture && !document.isPassThrough && !isSnipSelectionMode && document.activeTool == .text && !isEditingText)
            ? cursorLocation.flatMap { document.hitTestTextItem(at: $0)?.id }
            : nil

        for item in document.textItems {
            if item.id == editingTextItemID { continue }
            let shiftedBox = item.boundingBox.offsetBy(dx: offset.x, dy: offset.y)
            guard shiftedBox.intersects(bounds) else { continue }
            drawTextItem(item, isHovered: item.id == hoveredTextID, isDark: isDark, in: ctx)
        }
        ctx.restoreGState()

        // 4. Snip-to-Pin marquee overlay OR live minimal pen-tip cursor indicator
        if !suppressChromeForCapture {
            if isSnipSelectionMode {
                drawSnipMarqueeOverlay(in: ctx)
            } else if !document.isPassThrough, document.activeTool != .text, let cursorLocation {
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

    func currentSnipRect() -> CGRect? {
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

        case .text, .eraser:
            break
        }
        ctx.restoreGState()
    }

    private func drawTextItem(_ item: CanvasTextItem, isHovered: Bool, isDark: Bool, in ctx: CGContext) {
        let box = item.boundingBox
        if isHovered {
            ctx.saveGState()
            let highlightRect = box.insetBy(dx: -2, dy: -2)
            let path = CGPath(roundedRect: highlightRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(
                (isDark ? NSColor(calibratedRed: 0.14, green: 0.10, blue: 0.26, alpha: 0.26)
                        : NSColor(calibratedRed: 0.50, green: 0.32, blue: 0.92, alpha: 0.08)).cgColor
            )
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.76, green: 0.62, blue: 1.0, alpha: 0.72).cgColor)
            ctx.setLineWidth(1.1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.strokePath()
            ctx.restoreGState()
        }

        let attrs = CanvasTextStyle.attributes(
            color: item.color,
            fontSize: item.fontSize,
            isDark: isDark,
            withReadabilityShadow: true
        )
        let attrStr = NSAttributedString(string: item.text, attributes: attrs)
        // Slight width slack prevents sub-pixel rounding from introducing an extra line break after commit.
        let textRect = CGRect(
            x: box.minX + CanvasTextStyle.horizontalInset,
            y: box.minY + CanvasTextStyle.verticalInset,
            width: max(20, box.width - CanvasTextStyle.horizontalInset * 2 + 4),
            height: max(16, box.height - CanvasTextStyle.verticalInset * 2 + 2)
        )
        NSGraphicsContext.saveGraphicsState()
        attrStr.draw(in: textRect)
        NSGraphicsContext.restoreGraphicsState()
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
}
