import AppKit
import Observation
import SwiftUI
import VesperCore

/// Borderless, non-activating twilight-lavender Liquid Glass speech bubble panel that floats
/// naturally above Hiyori without ever stealing keyboard focus or interrupting active typing.
@MainActor
final class CompanionWhisperPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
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
}

/// Manages lifecycle, hover-pause auto-dismiss, and anchor placement of Hiyori's chat speech bubble.
@MainActor
final class CompanionWhisperController {
    var onTapWhisper: ((CompanionWhisper) -> Void)?
    var onJumpToExternalApp: ((String) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    private let state = CompanionWhisperState()
    private var panel: CompanionWhisperPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var currentAnchor: NSRect?

    var isShowingWhisper: Bool {
        state.isVisible
    }

    func show(_ whisper: CompanionWhisper, above headAnchor: NSRect) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        currentAnchor = headAnchor

        let panel = ensurePanel()
        state.whisper = whisper
        state.isHovered = false

        let frame = computeFrame(for: whisper, above: headAnchor)
        panel.setFrame(frame, display: true)
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        withAnimation(.spring(duration: 0.30, bounce: 0.20)) {
            state.isVisible = true
        }
        onVisibilityChanged?(true)

        scheduleAutoDismiss(after: whisper.displayDuration)
    }

    func reposition(above headAnchor: NSRect) {
        currentAnchor = headAnchor
        guard let panel, panel.isVisible, let whisper = state.whisper else { return }
        let frame = computeFrame(for: whisper, above: headAnchor)
        panel.setFrame(frame, display: true)
    }

    func dismiss(animated: Bool = true) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        guard let panel else { return }
        let wasVisible = state.isVisible || panel.isVisible

        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                state.isVisible = false
            }
            if wasVisible {
                onVisibilityChanged?(false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                guard let self, !self.state.isVisible else { return }
                self.panel?.orderOut(nil)
                self.state.whisper = nil
            }
        } else {
            state.isVisible = false
            state.whisper = nil
            panel.orderOut(nil)
            if wasVisible {
                onVisibilityChanged?(false)
            }
        }
    }

    private func scheduleAutoDismiss(after delay: TimeInterval) {
        dismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state.isHovered {
                    self.scheduleAutoDismiss(after: 2.2)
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
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func computeFrame(for whisper: CompanionWhisper, above headAnchor: NSRect) -> NSRect {
        let message = whisper.message
        let width: CGFloat = min(296, max(210, CGFloat(message.count) * 12.2 + 52))
        let estimatedLines = max(1, Int(ceil(Double(message.count) / 16.0)))
        let height: CGFloat = CGFloat(estimatedLines) * 21 + 60

        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(headAnchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let margin: CGFloat = 12
        var x = headAnchor.minX + 24
        x = min(max(x, screenFrame.minX + margin), screenFrame.maxX - width - margin)
        var y = headAnchor.maxY - 6
        y = min(max(y, screenFrame.minY + margin), screenFrame.maxY - height - margin)

        return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }
}

/// Integrated rounded chat-bubble silhouette with a soft curved tail pointing down toward Hiyori.
private struct ChatSpeechBubbleShape: Shape {
    let cornerRadius: CGFloat
    let tailHeight: CGFloat
    let tailOffsetX: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, (rect.height - tailHeight) * 0.5)
        let bodyBottom = rect.maxY - tailHeight
        let tx = min(max(tailOffsetX, r + 10), rect.maxX - r - 20)

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: bodyBottom - r))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: bodyBottom - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        // Bottom edge right -> curved speech tail -> bottom edge left
        p.addLine(to: CGPoint(x: tx + 14, y: bodyBottom))
        p.addQuadCurve(
            to: CGPoint(x: tx - 3, y: rect.maxY),
            control: CGPoint(x: tx + 6, y: bodyBottom + tailHeight * 0.72)
        )
        p.addQuadCurve(
            to: CGPoint(x: tx - 2, y: bodyBottom),
            control: CGPoint(x: tx + 1, y: bodyBottom + tailHeight * 0.35)
        )
        p.addLine(to: CGPoint(x: rect.minX + r, y: bodyBottom))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: bodyBottom - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

private struct CompanionWhisperBubbleView: View {
    @Bindable var state: CompanionWhisperState
    let onTapBubble: () -> Void
    let onJumpExternal: (String) -> Void
    let onHoverChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let bubbleShape = ChatSpeechBubbleShape(cornerRadius: 18, tailHeight: 10, tailOffsetX: 34)

    private var bubbleFillColors: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.20, green: 0.14, blue: 0.34).opacity(0.74),
                Color(red: 0.13, green: 0.10, blue: 0.25).opacity(0.82)
            ]
        }
        return [
            Color(red: 0.98, green: 0.96, blue: 1.0).opacity(0.92),
            Color(red: 0.94, green: 0.90, blue: 1.0).opacity(0.86)
        ]
    }

    private var bubbleBorderColors: [Color] {
        [
            GlassTokens.softLilac.opacity(state.isHovered ? 0.72 : 0.48),
            GlassTokens.primaryPurple.opacity(0.24)
        ]
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        ZStack {
            bubbleShape.fill(.ultraThinMaterial)
            bubbleShape.fill(
                LinearGradient(colors: bubbleFillColors, startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            bubbleShape.stroke(
                LinearGradient(colors: bubbleBorderColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.9
            )
        }
        .shadow(
            color: GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.36 : 0.16),
            radius: 14,
            y: 5
        )
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let whisper = state.whisper {
                VStack(alignment: .leading, spacing: 5) {
                    Text(whisper.message)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.95) : Color(red: 0.16, green: 0.12, blue: 0.28))
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    if state.isHovered {
                        HStack(spacing: 8) {
                            Text("点气泡聊聊 · 点我收起")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.80 : 0.92))

                            Spacer(minLength: 4)

                            if let source = whisper.sourceLabel, let bundleID = whisper.targetBundleID {
                                Button {
                                    onJumpExternal(bundleID)
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "arrow.up.forward.app")
                                            .font(.system(size: 9, weight: .semibold))
                                        Text("切回 \(source)")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(GlassTokens.primaryPurple.opacity(0.78), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 11)
                .padding(.bottom, 21) // Extra 10pt accounts cleanly for the integrated speech tail
                .background(bubbleBackground)
                .contentShape(bubbleShape)
                .onTapGesture(perform: onTapBubble)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.16)) {
                        onHoverChange(hovering)
                    }
                }
                .opacity(state.isVisible ? 1.0 : 0.0)
                .scaleEffect(state.isVisible ? 1.0 : 0.88, anchor: UnitPoint(x: 0.14, y: 1.0))
                .offset(y: state.isVisible ? 0 : 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(6)
    }
}
