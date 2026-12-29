import CoreGraphics
import Foundation

public enum CanvasTool: String, CaseIterable, Sendable, Codable, Identifiable {
    case pen
    case text
    case highlighter
    case arrow
    case eraser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pen: return "钢笔"
        case .text: return "文字"
        case .highlighter: return "荧光笔"
        case .arrow: return "箭头"
        case .eraser: return "橡皮"
        }
    }

    public var shortcutLabel: String {
        switch self {
        case .pen: return "1"
        case .text: return "T"
        case .highlighter: return "2"
        case .arrow: return "3"
        case .eraser: return "E"
        }
    }

    public var symbolName: String {
        switch self {
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .highlighter: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .eraser: return "eraser"
        }
    }
}

public enum CanvasColorPreset: String, CaseIterable, Sendable, Codable, Identifiable {
    case amethyst
    case coral
    case amber
    case mint
    case adaptiveInk

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .amethyst: return "星云紫"
        case .coral: return "珊瑚红"
        case .amber: return "琥珀黄"
        case .mint: return "薄荷青"
        case .adaptiveInk: return "粉笔白 / 墨黑"
        }
    }

    /// Returns sRGB components `(r, g, b)` calibrated for high contrast over both dark and light screens.
    public func rgba(isDarkAppearance: Bool) -> (r: Double, g: Double, b: Double) {
        switch self {
        case .amethyst:
            return isDarkAppearance ? (0.74, 0.56, 1.00) : (0.48, 0.25, 0.90)
        case .coral:
            return isDarkAppearance ? (1.00, 0.39, 0.49) : (0.90, 0.20, 0.32)
        case .amber:
            return isDarkAppearance ? (1.00, 0.80, 0.34) : (0.88, 0.54, 0.05)
        case .mint:
            return isDarkAppearance ? (0.32, 0.92, 0.74) : (0.04, 0.62, 0.48)
        case .adaptiveInk:
            return isDarkAppearance ? (0.97, 0.96, 1.00) : (0.12, 0.11, 0.18)
        }
    }
}

public enum CanvasBackdropMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case clear
    case frostedPaper

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clear: return "透明屏幕"
        case .frostedPaper: return "磨砂点阵纸"
        }
    }
}

public struct CanvasPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var timestamp: Double
    public var pressure: Double?

    public init(x: Double, y: Double, timestamp: Double, pressure: Double? = nil) {
        self.x = x
        self.y = y
        self.timestamp = timestamp
        self.pressure = pressure
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public struct CanvasStroke: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let tool: CanvasTool
    public let color: CanvasColorPreset
    public let baseWidth: Double
    public var points: [CanvasPoint]
    public var isStraightLine: Bool
    public let isFading: Bool
    public let createdAt: Double
    public var endedAt: Double?

    public init(
        id: UUID = UUID(),
        tool: CanvasTool,
        color: CanvasColorPreset,
        baseWidth: Double,
        points: [CanvasPoint] = [],
        isStraightLine: Bool = false,
        isFading: Bool = false,
        createdAt: Double,
        endedAt: Double? = nil
    ) {
        self.id = id
        self.tool = tool
        self.color = color
        self.baseWidth = baseWidth
        self.points = points
        self.isStraightLine = isStraightLine
        self.isFading = isFading
        self.createdAt = createdAt
        self.endedAt = endedAt
    }

    public var boundingBox: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        let pad = max(baseWidth * 1.2, 6.0)
        return CGRect(
            x: minX - pad,
            y: minY - pad,
            width: (maxX - minX) + pad * 2.0,
            height: (maxY - minY) + pad * 2.0
        )
    }

    /// Computes live opacity in `[0, 1]` for laser-fade strokes after `endedAt`.
    public func opacity(at now: Double, holdDuration: Double = 1.6, fadeDuration: Double = 0.9) -> Double {
        guard isFading, let endedAt else { return 1.0 }
        let elapsed = now - endedAt
        if elapsed <= holdDuration { return 1.0 }
        let fadeElapsed = elapsed - holdDuration
        if fadeElapsed >= fadeDuration { return 0.0 }
        let u = fadeElapsed / max(fadeDuration, 0.01)
        // Smooth ease-out dissolve
        return max(0.0, 1.0 - u * u)
    }
}

/// A committed text annotation anchored by its top-left point in document coordinates
/// (AppKit non-flipped coordinates where larger `y` is higher on screen).
public struct CanvasTextItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var origin: CGPoint
    public var text: String
    public var color: CanvasColorPreset
    public var fontSize: Double
    public var measuredSize: CGSize
    public let createdAt: Double

    public init(
        id: UUID = UUID(),
        origin: CGPoint,
        text: String,
        color: CanvasColorPreset,
        fontSize: Double,
        measuredSize: CGSize,
        createdAt: Double
    ) {
        self.id = id
        self.origin = origin
        self.text = text
        self.color = color
        self.fontSize = fontSize
        self.measuredSize = measuredSize
        self.createdAt = createdAt
    }

    public var boundingBox: CGRect {
        let width = max(Double(measuredSize.width), 28.0)
        let height = max(Double(measuredSize.height), fontSize * 1.4)
        return CGRect(
            x: Double(origin.x),
            y: Double(origin.y) - height,
            width: width,
            height: height
        )
    }
}
