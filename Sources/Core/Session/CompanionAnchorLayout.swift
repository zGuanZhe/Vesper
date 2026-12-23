import CoreGraphics
import Foundation

public struct CompanionCardPlacement: Sendable, Equatable {
    public let origin: CGPoint
    public let growsUpward: Bool

    public init(origin: CGPoint, growsUpward: Bool) {
        self.origin = origin
        self.growsUpward = growsUpward
    }
}

/// Pure geometry and cue logic for anchoring a Vesper floating card above the Live2D companion
/// and inferring subtle Live2D expressions from streaming assistant replies.
public enum CompanionAnchorLayout {
    /// Computes the initial bottom-left origin for a card placed directly above the companion's head.
    /// Uses macOS screen coordinates (Y increases upward).
    /// When there isn't enough space above the companion, falls back gracefully to the side or below.
    public static func placedOriginAbove(
        companionFrame: CGRect,
        cardSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = 8,
        margin: CGFloat = 14
    ) -> CompanionCardPlacement {
        let preferredX = companionFrame.midX - cardSize.width * 0.5
        let clampedX = min(
            max(preferredX, visibleFrame.minX + margin),
            visibleFrame.maxX - cardSize.width - margin
        )

        let aboveY = companionFrame.maxY + gap
        if aboveY + cardSize.height <= visibleFrame.maxY - margin {
            return CompanionCardPlacement(
                origin: CGPoint(x: clampedX, y: aboveY),
                growsUpward: true
            )
        }

        // Not enough vertical room above head: place beside the companion on whichever side has more room.
        let spaceLeft = companionFrame.minX - visibleFrame.minX
        let spaceRight = visibleFrame.maxX - companionFrame.maxX
        let sideY = min(
            max(companionFrame.maxY - cardSize.height, visibleFrame.minY + margin),
            visibleFrame.maxY - cardSize.height - margin
        )
        if spaceLeft >= cardSize.width + gap + margin || spaceLeft >= spaceRight {
            let sideX = max(visibleFrame.minX + margin, companionFrame.minX - cardSize.width - gap)
            return CompanionCardPlacement(
                origin: CGPoint(x: sideX, y: sideY),
                growsUpward: false
            )
        } else {
            let sideX = min(visibleFrame.maxX - cardSize.width - margin, companionFrame.maxX + gap)
            return CompanionCardPlacement(
                origin: CGPoint(x: sideX, y: sideY),
                growsUpward: false
            )
        }
    }

    /// Computes the resized frame when card content grows or shrinks.
    /// When `growsUpward` is true, the card's bottom edge stays anchored above the companion's head
    /// so streaming responses never cover the character's face.
    public static func resizedFrame(
        currentFrame: CGRect,
        targetSize: CGSize,
        growsUpward: Bool,
        visibleFrame: CGRect,
        margin: CGFloat = 14
    ) -> CGRect {
        var newX = growsUpward
            ? currentFrame.midX - targetSize.width * 0.5
            : currentFrame.origin.x
        var newY = growsUpward
            ? currentFrame.origin.y
            : currentFrame.maxY - targetSize.height

        newX = min(max(newX, visibleFrame.minX + margin), visibleFrame.maxX - targetSize.width - margin)
        if newY < visibleFrame.minY + margin {
            newY = visibleFrame.minY + margin
        }
        if newY + targetSize.height > visibleFrame.maxY - margin {
            newY = visibleFrame.maxY - targetSize.height - margin
        }

        return CGRect(x: newX, y: newY, width: targetSize.width, height: targetSize.height)
    }

    /// Infers a restrained `CompanionMood` from accumulated recent assistant text so both
    /// OpenAI-compatible and Antigravity streams trigger natural expressions even without `[mood:]` tags.
    public static func inferMood(from text: String) -> CompanionMood? {
        guard !text.isEmpty else { return nil }
        let tail = text.count > 160 ? String(text.suffix(160)) : text
        if tail.contains("吃醋") || tail.contains("补偿") || tail.contains("鼓脸") || tail.contains("不许") || tail.contains("别的助手") {
            return .pout
        }
        if tail.contains("死规矩") || tail.contains("强迫") || tail.contains("别扭") || tail.contains("没必要") || tail.contains("不合理") {
            return .shadow
        }
        if tail.contains("欸嘿") || tail.contains("好开心") || tail.contains("真好呢") || tail.contains("跑绿了") || tail.contains("搞定") {
            return .happy
        }
        if tail.contains("嘿嘿") || tail.contains("不好意思") || tail.contains("害羞") || tail.contains("脸红") {
            return .blush
        }
        if tail.contains("太好了") || tail.contains("真不错") || tail.contains("好厉害") || tail.contains("惊喜") || tail.contains("眼前一亮") {
            return .star
        }
        if tail.contains("抱歉") || tail.contains("委屈") || tail.contains("心疼") || tail.contains("辛苦啰") {
            return .tears
        }
        if tail.contains("呜姆") || tail.contains("奇怪") || tail.contains("原来如此") || tail.contains("仔细看看") {
            return .curious
        }
        if tail.contains("犯困") || tail.contains("打盹") || tail.contains("晚安") || tail.contains("早点睡") {
            return .sleepy
        }
        return nil
    }

    /// Infers an optional gentle Live2D expression name matching the bundled Hiyori soul expressions
    /// (`happy`, `blush`, `pout`, `star_eye`, `tears`, `shadow`) from recent assistant reply text.
    public static func inferExpression(from text: String) -> String? {
        inferMood(from: text)?.live2DExpressionName
    }
}
