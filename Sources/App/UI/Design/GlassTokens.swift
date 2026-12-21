import SwiftUI

enum GlassTokens {
    static let outerCornerRadius: CGFloat = 24
    static let cardPadding: CGFloat = 10
    // Exact concentric corner math: outer (24) - padding (10) = 14.
    static let innerCornerRadius: CGFloat = 14
    static let chipCornerRadius: CGFloat = 11

    // Refined proportions tuned for MacBook Air: 2-3 side-by-side windows stay comfortable.
    static let compactWidth: CGFloat = 344
    static let expandedWidth: CGFloat = 392
    static let branchWidth: CGFloat = 356
    static let minSqueezedWidth: CGFloat = 296
    static let windowGap: CGFloat = 12

    static let minPanelHeight: CGFloat = 108
    static let maxPanelHeight: CGFloat = 480
    static let headerHeight: CGFloat = 38

    static let maxContextHeight: CGFloat = 136
    static let maxConversationHeight: CGFloat = 330

    static let presentSpring = Animation.spring(duration: 0.24, bounce: 0.14)
    static let morphSpring = Animation.spring(duration: 0.28, bounce: 0.08)
    static let chipSpring = Animation.spring(duration: 0.24, bounce: 0.12)
    static let resizeDuration: TimeInterval = 0.24
    static let reflowDuration: TimeInterval = 0.28
    static let streamingResizeDuration: TimeInterval = 0.12
    static let screenMargin: CGFloat = 16

    // Semantic liquid-glass accent hues (delicate translucent glows, never opaque stickers).
    static let primaryBlue = Color(red: 0.24, green: 0.57, blue: 1.0)
    static let branchViolet = Color(red: 0.63, green: 0.45, blue: 1.0)
    static let copyMint = Color(red: 0.22, green: 0.78, blue: 0.66)
    static let pinAmber = Color(red: 1.0, green: 0.68, blue: 0.22)
}
