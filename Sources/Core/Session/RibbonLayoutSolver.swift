import Foundation

public struct RibbonItemSpec: Sendable, Equatable {
    public let id: UUID
    public let idealWidth: Double
    public let minWidth: Double
    public let height: Double

    public init(id: UUID, idealWidth: Double, minWidth: Double, height: Double) {
        self.id = id
        self.idealWidth = idealWidth
        self.minWidth = minWidth
        self.height = height
    }
}

public struct RibbonSlot: Sendable, Equatable {
    public let id: UUID
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(id: UUID, x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
}

/// Computes side-by-side non-overlapping horizontal placement for floating cards.
/// Automatically shifts the group inside the screen bounds and smoothly compresses widths
/// proportionally when many branch windows are open at once.
public enum RibbonLayoutSolver {
    public static func solve(
        items: [RibbonItemSpec],
        anchorIndex: Int,
        anchorMinX: Double,
        anchorTopY: Double,
        visibleMinX: Double,
        visibleMaxX: Double,
        visibleMinY: Double,
        visibleMaxY: Double,
        margin: Double = 16,
        gap: Double = 12
    ) -> [RibbonSlot] {
        guard !items.isEmpty else { return [] }

        let safeAnchor = min(max(anchorIndex, 0), items.count - 1)
        let usableLeft = visibleMinX + margin
        let usableRight = visibleMaxX - margin
        let availableWidth = max(120, usableRight - usableLeft)
        let totalGap = gap * Double(max(0, items.count - 1))

        let idealWidths = items.map(\.idealWidth)
        let minWidths = items.map(\.minWidth)
        let idealTotal = idealWidths.reduce(0, +) + totalGap

        let resolvedWidths: [Double]
        var effectiveGap = gap

        if idealTotal <= availableWidth {
            resolvedWidths = idealWidths
        } else {
            // Shrink gap slightly first (12 -> 8) before squeezing card widths, keeping airy feel.
            let tighterGap = min(gap, 8)
            let tighterTotalGap = tighterGap * Double(max(0, items.count - 1))
            let widthBudget = max(Double(items.count) * 200, availableWidth - tighterTotalGap)
            let sumIdeal = idealWidths.reduce(0, +)
            let sumMin = minWidths.reduce(0, +)

            if widthBudget >= sumIdeal {
                effectiveGap = tighterGap
                resolvedWidths = idealWidths
            } else if widthBudget >= sumMin {
                effectiveGap = tighterGap
                let reducible = max(1, sumIdeal - sumMin)
                let excess = sumIdeal - widthBudget
                let ratio = excess / reducible
                resolvedWidths = zip(idealWidths, minWidths).map { ideal, minimum in
                    floor(ideal - (ideal - minimum) * ratio)
                }
            } else {
                // Extreme case (5+ branches): clamp to minWidth and distribute evenly inside bounds.
                effectiveGap = tighterGap
                resolvedWidths = minWidths
            }
        }

        // Start by anchoring the parent card near its current X, then place siblings to its left/right.
        let widthBeforeAnchor = resolvedWidths[..<safeAnchor].reduce(0, +) + effectiveGap * Double(safeAnchor)
        let totalWidth = resolvedWidths.reduce(0, +) + effectiveGap * Double(max(0, items.count - 1))

        var startX = anchorMinX - widthBeforeAnchor
        if startX + totalWidth > usableRight {
            startX = usableRight - totalWidth
        }
        if startX < usableLeft {
            startX = usableLeft
        }

        // If even minWidths exceed screen width, compress step spacing so all windows stay on-screen.
        let overflow = (startX + totalWidth) - usableRight
        let stepAdjustment: Double
        if overflow > 0 && items.count > 1 {
            stepAdjustment = overflow / Double(items.count - 1)
        } else {
            stepAdjustment = 0
        }

        var cursorX = startX
        var slots: [RibbonSlot] = []
        slots.reserveCapacity(items.count)

        for (idx, item) in items.enumerated() {
            let w = resolvedWidths[idx]
            let h = item.height
            let clampedTopY = min(anchorTopY, visibleMaxY - margin)
            var y = clampedTopY - h
            if y < visibleMinY + margin {
                y = visibleMinY + margin
            }
            let x = min(max(cursorX, usableLeft), usableRight - w)
            slots.append(RibbonSlot(id: item.id, x: x, y: y, width: w, height: h))
            cursorX += w + effectiveGap - stepAdjustment
        }

        return slots
    }
}
