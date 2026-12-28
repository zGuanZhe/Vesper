import AppKit
import Observation
import OSLog
import SwiftUI
import VesperCore

/// Transparent, non-activating panel hosting Hiyori's asymmetric Liquid Glass chat bubble.
/// Uses `hasShadow = false` with generous SwiftUI outer padding so native `.glassEffect`
/// renders cleanly without AppKit's dark window bezel outline or clipped shadows.
@MainActor
final class CompanionWhisperPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Stay strictly above CompanionPetPanel (.statusBar) so the chat bubble is never occluded
        // or intercepted by the companion's temporary tap-to-dismiss overlay.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    func updateAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            appearance = nil
        case .light:
            appearance = NSAppearance(named: .aqua)
        case .dark:
            appearance = NSAppearance(named: .darkAqua)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@Observable
@MainActor
final class CompanionWhisperState {
    var whisper: CompanionWhisper?
    var isVisible: Bool = false
    var isHovered: Bool = false
    var reduceTransparency: Bool = false
}

/// Manages lifecycle, hover-pause auto-dismiss, gentle float animation, and anchor placement
/// of Hiyori's lavender-tinted chat bubble.
@MainActor
final class CompanionWhisperController {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "whisper")
    /// Transparent gutter around the glass bubble so shadows & soft glow never clip against window edges.
    static let shadowPadding: CGFloat = 18

    var onTapWhisper: ((CompanionWhisper) -> Void)?
    var onJumpToExternalApp: ((String) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    private let state = CompanionWhisperState()
    private var panel: CompanionWhisperPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var appearanceMode: AppearanceMode = .system
    private var showGeneration: Int = 0

    var isShowingWhisper: Bool {
        state.isVisible
    }

    func updateAppearance(_ mode: AppearanceMode) {
        appearanceMode = mode
        panel?.updateAppearance(mode)
    }

    func show(_ whisper: CompanionWhisper, above headAnchor: NSRect) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        showGeneration += 1

        let panel = ensurePanel()
        panel.updateAppearance(appearanceMode)
        state.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        state.whisper = whisper
        state.isHovered = false
        state.isVisible = true

        let targetFrame = computeFrame(for: whisper, above: headAnchor)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if reduceMotion {
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        } else {
            let startFrame = targetFrame.offsetBy(dx: 0, dy: -6)
            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
                panel.animator().alphaValue = 1.0
            }
        }

        Self.logger.info("show kind=\(whisper.kind.rawValue, privacy: .public) mood=\(whisper.mood.rawValue, privacy: .public) frame=(\(targetFrame.origin.x), \(targetFrame.origin.y), \(targetFrame.width), \(targetFrame.height))")
        onVisibilityChanged?(true)
        scheduleAutoDismiss(after: whisper.displayDuration)
    }

    func reposition(above headAnchor: NSRect) {
        guard let panel, panel.isVisible, state.isVisible, let whisper = state.whisper else { return }
        let frame = computeFrame(for: whisper, above: headAnchor)
        panel.setFrame(frame, display: true)
    }

    func dismiss(animated: Bool = true) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        guard let panel else { return }
        let wasVisible = state.isVisible || panel.isVisible
        guard wasVisible else { return }

        showGeneration += 1
        let gen = showGeneration
        state.isVisible = false
        onVisibilityChanged?(false)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            state.whisper = nil
            return
        }

        let endFrame = panel.frame.offsetBy(dx: 0, dy: -4)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.showGeneration == gen else { return }
                self.panel?.orderOut(nil)
                self.panel?.alphaValue = 1.0
                self.state.whisper = nil
            }
        })
    }

    private func scheduleAutoDismiss(after delay: TimeInterval) {
        dismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state.isHovered {
                    self.scheduleAutoDismiss(after: 2.0)
                } else {
                    self.dismiss(animated: true)
                }
            }
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(3.5, delay), execute: item)
    }

    private func ensurePanel() -> CompanionWhisperPanel {
        if let panel { return panel }
        let initial = NSRect(x: 0, y: 0, width: 280, height: 96)
        let newPanel = CompanionWhisperPanel(contentRect: initial)

        let rootView = CompanionWhisperBubbleView(
            state: state,
            onTapBubble: { [weak self] in
                guard let self, let active = self.state.whisper else { return }
                self.dismiss(animated: true)
                self.onTapWhisper?(active)
            },
            onJumpExternal: { [weak self] bundleID in
                self?.dismiss(animated: true)
                self?.onJumpToExternalApp?(bundleID)
            },
            onHoverChange: { [weak self] hovering in
                guard let self else { return }
                self.state.isHovered = hovering
                if !hovering, let active = self.state.whisper, self.state.isVisible {
                    self.scheduleAutoDismiss(after: min(3.8, active.displayDuration))
                }
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        // Prevent SwiftUI intrinsic sizing from overriding AppKit panel frames.
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hosting
        newPanel.updateAppearance(appearanceMode)
        self.panel = newPanel
        return newPanel
    }

    private func computeFrame(for whisper: CompanionWhisper, above headAnchor: NSRect) -> NSRect {
        let pad = Self.shadowPadding
        let horizontalPadding: CGFloat = 14
        let topPadding: CGFloat = 9
        let bottomPadding: CGFloat = 10
        let showsMetaHeader = Self.shouldShowMetaHeader(for: whisper)
        let headerHeight: CGFloat = showsMetaHeader ? 16 : 0
        let headerGap: CGFloat = showsMetaHeader ? 4 : 0

        let bodyFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let maxTextWidth: CGFloat = 248
        let minBubbleWidth: CGFloat = showsMetaHeader ? 218 : 132
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.0
        paragraph.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .paragraphStyle: paragraph]

        let singleLineWidth = ceil((whisper.message as NSString).size(withAttributes: attrs).width)
        let headerNaturalWidth = showsMetaHeader ? estimateHeaderWidth(for: whisper) : 0
        let desiredContentWidth = max(singleLineWidth, headerNaturalWidth)
        let textWidth = min(maxTextWidth, max(minBubbleWidth - horizontalPadding * 2, desiredContentWidth))

        let textBounds = (whisper.message as NSString).boundingRect(
            with: NSSize(width: textWidth, height: 240),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )

        let bubbleWidth = ceil(textWidth + horizontalPadding * 2)
        let bubbleHeight = ceil(topPadding + headerHeight + headerGap + textBounds.height + bottomPadding)
        let width = bubbleWidth + pad * 2
        let height = bubbleHeight + pad * 2

        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(headAnchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let margin: CGFloat = 6
        // Offset by shadowPadding so the visible bubble's tight bottom-left corner hugs lightly above Hiyori's hair.
        var x = headAnchor.minX + 36 - pad
        x = min(max(x, screenFrame.minX + margin - pad), screenFrame.maxX - width + pad - margin)
        var y = headAnchor.maxY - 6 - pad
        y = min(max(y, screenFrame.minY + margin - pad), screenFrame.maxY - height + pad - margin)

        return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }

    static func shouldShowMetaHeader(for whisper: CompanionWhisper) -> Bool {
        if whisper.kind == .externalAgentTask {
            return true
        }
        return (whisper.topicLabel != nil && !whisper.topicLabel!.isEmpty)
            || (whisper.durationLabel != nil && !whisper.durationLabel!.isEmpty)
    }

    private func estimateHeaderWidth(for whisper: CompanionWhisper) -> CGFloat {
        let metaFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        var parts: [String] = []
        if let source = whisper.sourceLabel, !source.isEmpty { parts.append(source) }
        if let duration = whisper.durationLabel, !duration.isEmpty { parts.append(duration) }
        if let topic = whisper.topicLabel, !topic.isEmpty { parts.append(String(topic.prefix(12))) }
        guard !parts.isEmpty else { return 0 }
        let joined = parts.joined(separator: " · ")
        let w = ceil((joined as NSString).size(withAttributes: [.font: metaFont]).width)
        return w + 42
    }
}

private struct CompanionWhisperBubbleView: View {
    @Bindable var state: CompanionWhisperState
    let onTapBubble: () -> Void
    let onJumpExternal: (String) -> Void
    let onHoverChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// Asymmetric modern IM chat bubble shape whose tightened bottom-left corner leans naturally toward Hiyori.
    private let bubbleShape = UnevenRoundedRectangle(
        topLeadingRadius: 17,
        bottomLeadingRadius: 4,
        bottomTrailingRadius: 17,
        topTrailingRadius: 17,
        style: .continuous
    )

    private var lavenderGlassTint: Color {
        if colorScheme == .dark {
            return Color(red: 0.16, green: 0.10, blue: 0.30).opacity(state.isHovered ? 0.44 : 0.36)
        }
        return GlassTokens.primaryPurple.opacity(state.isHovered ? 0.20 : 0.13)
    }

    private var softVioletWash: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [
                    GlassTokens.softLilac.opacity(state.isHovered ? 0.13 : 0.08),
                    GlassTokens.branchViolet.opacity(state.isHovered ? 0.12 : 0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.20),
                GlassTokens.softLilac.opacity(state.isHovered ? 0.16 : 0.10)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var softHighlightRim: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [
                    Color(red: 0.88, green: 0.80, blue: 1.0).opacity(state.isHovered ? 0.38 : 0.24),
                    GlassTokens.primaryPurple.opacity(0.08),
                    GlassTokens.softLilac.opacity(0.14)
                ]
                : [
                    Color.white.opacity(0.75),
                    GlassTokens.softLilac.opacity(0.28)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var solidFallbackFill: Color {
        colorScheme == .dark
            ? Color(red: 0.18, green: 0.13, blue: 0.29)
            : Color(red: 0.96, green: 0.93, blue: 1.0)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let whisper = state.whisper {
                let showsMeta = CompanionWhisperController.shouldShowMetaHeader(for: whisper)
                let bubbleContent = VStack(alignment: .leading, spacing: 4) {
                    if showsMeta {
                        headerRow(for: whisper)
                    }

                    Text(whisper.message)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.94) : Color(red: 0.16, green: 0.12, blue: 0.28))
                        .lineSpacing(3.0)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 10)
                .background(softVioletWash, in: bubbleShape)
                .overlay {
                    bubbleShape
                        .strokeBorder(softHighlightRim, lineWidth: 0.55)
                        .allowsHitTesting(false)
                }

                Group {
                    if state.reduceTransparency {
                        bubbleContent
                            .background(solidFallbackFill, in: bubbleShape)
                    } else {
                        bubbleContent
                            .glassEffect(.clear.tint(lavenderGlassTint), in: bubbleShape)
                    }
                }
                .shadow(
                    color: GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.22 : 0.12),
                    radius: 10,
                    y: 4
                )
                .contentShape(bubbleShape)
                .onTapGesture(perform: onTapBubble)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.16)) {
                        onHoverChange(hovering)
                    }
                }
            }
        }
        .padding(CompanionWhisperController.shadowPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    @ViewBuilder
    private func headerRow(for whisper: CompanionWhisper) -> some View {
        HStack(spacing: 5) {
            if let source = whisper.sourceLabel, !source.isEmpty {
                Text(source)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.90 : 0.95))
                    .lineLimit(1)
            }

            if let topic = whisper.topicLabel, !topic.isEmpty {
                Text("·")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(topic)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let duration = whisper.durationLabel, !duration.isEmpty {
                Text("·")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(duration)
                    .font(.system(size: 10.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary.opacity(0.80))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if state.isHovered, let bundleID = whisper.targetBundleID, !bundleID.isEmpty {
                Button {
                    onJumpExternal(bundleID)
                } label: {
                    HStack(spacing: 2.5) {
                        Text("切回")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.92) : GlassTokens.branchViolet)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.28 : 0.16),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            } else if whisper.topicLabel != nil, let duration = whisper.durationLabel, !duration.isEmpty {
                Text(duration)
                    .font(.system(size: 10, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary.opacity(0.75))
                    .lineLimit(1)
            }
        }
        .frame(height: 16)
    }
}
