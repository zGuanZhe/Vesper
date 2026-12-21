import SwiftUI

enum GlassTokens {
    static let outerCornerRadius: CGFloat = 26
    static let cardPadding: CGFloat = 12
    // Exact concentric corner math: outer (26) - padding (12) = 14.
    static let innerCornerRadius: CGFloat = 14
    static let chipCornerRadius: CGFloat = 12

    static let compactWidth: CGFloat = 384
    static let expandedWidth: CGFloat = 468
    static let minPanelHeight: CGFloat = 118
    static let maxPanelHeight: CGFloat = 620
    static let headerHeight: CGFloat = 42

    static let maxContextHeight: CGFloat = 172
    static let maxConversationHeight: CGFloat = 420

    static let presentSpring = Animation.spring(duration: 0.24, bounce: 0.14)
    static let morphSpring = Animation.spring(duration: 0.30, bounce: 0.08)
    static let chipSpring = Animation.spring(duration: 0.26, bounce: 0.12)
    static let resizeDuration: TimeInterval = 0.24
    static let streamingResizeDuration: TimeInterval = 0.12
    static let screenMargin: CGFloat = 16
}
