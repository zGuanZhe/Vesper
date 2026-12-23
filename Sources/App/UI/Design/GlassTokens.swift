import SwiftUI

enum GlassTokens {
    static let outerCornerRadius: CGFloat = 24
    static let cardPadding: CGFloat = 10
    // Exact concentric corner math: outer (24) - padding (10) = 14.
    static let innerCornerRadius: CGFloat = 14
    static let chipCornerRadius: CGFloat = 11

    // Refined proportions tuned for MacBook Air: 2-3 side-by-side windows stay comfortable.
    static let compactWidth: CGFloat = 352
    static let expandedWidth: CGFloat = 404
    static let branchWidth: CGFloat = 360
    static let minSqueezedWidth: CGFloat = 296
    static let windowGap: CGFloat = 12

    static let minPanelHeight: CGFloat = 108
    static let maxPanelHeight: CGFloat = 500
    static let headerHeight: CGFloat = 38

    static let maxContextHeight: CGFloat = 136
    static let maxConversationHeight: CGFloat = 348

    static let presentSpring = Animation.spring(duration: 0.24, bounce: 0.14)
    static let morphSpring = Animation.spring(duration: 0.28, bounce: 0.08)
    static let chipSpring = Animation.spring(duration: 0.24, bounce: 0.12)
    static let resizeDuration: TimeInterval = 0.24
    static let reflowDuration: TimeInterval = 0.28
    static let streamingResizeDuration: TimeInterval = 0.12
    static let screenMargin: CGFloat = 16

    // Unified Amethyst & Lavender purple-only liquid glass palette.
    static let primaryPurple = Color(red: 0.64, green: 0.44, blue: 1.0)
    static let branchViolet = Color(red: 0.52, green: 0.34, blue: 0.94)
    static let softLilac = Color(red: 0.77, green: 0.63, blue: 1.0)
    static let orchidGlow = Color(red: 0.71, green: 0.51, blue: 0.99)
    static let stopPlum = Color(red: 0.69, green: 0.34, blue: 0.78)
    static let dangerRed = Color(red: 0.95, green: 0.27, blue: 0.34)

    // Semantic aliases preserved for existing call sites (strictly within the purple spectrum).
    static let primaryBlue = primaryPurple
    static let copyMint = softLilac
    static let pinAmber = orchidGlow
}
