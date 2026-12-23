import AppKit
import Observation
import SwiftUI
import VesperCore

/// Borderless, non-activating twilight-violet Liquid Glass whisper panel that appears softly
/// above Hiyori without ever stealing keyboard focus or interrupting active typing.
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

/// Manages lifecycle, hover-pause auto-dismiss, and anchor placement of Hiyori's whisper bubble.
@MainActor
final class CompanionWhisperController {
    var onTapWhisper: ((CompanionWhisper) -> Void)?

    private let state = CompanionWhisperState()
    private var panel: CompanionWhisperPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var currentAnchor: NSRect?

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

        withAnimation(.spring(duration: 0.30, bounce: 0.16)) {
            state.isVisible = true
        }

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

        if animated {
            withAnimation(.easeOut(duration: 0.24)) {
                state.isVisible = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                guard let self, !self.state.isVisible else { return }
                self.panel?.orderOut(nil)
                self.state.whisper = nil
            }
        } else {
            state.isVisible = false
            state.whisper = nil
            panel.orderOut(nil)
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
        let initial = NSRect(x: 0, y: 0, width: 276, height: 84)
        let newPanel = CompanionWhisperPanel(contentRect: initial)

        let rootView = CompanionWhisperBubbleView(
            state: state,
            onTap: { [weak self] in
                guard let self, let active = self.state.whisper else { return }
                self.dismiss(animated: true)
                self.onTapWhisper?(active)
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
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
        let width: CGFloat = min(296, max(220, CGFloat(message.count) * 11.5 + 56))
        let estimatedLines = max(1, Int(ceil(Double(message.count) / 17.0)))
        let extraFooter: CGFloat = (whisper.sourceLabel != nil && whisper.targetBundleID != nil) ? 18 : 0
        let height: CGFloat = CGFloat(estimatedLines) * 20 + 44 + extraFooter

        let screenFrame = NSScreen.screens.first(where: { $0.frame.intersects(headAnchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let margin: CGFloat = 14
        var x = headAnchor.minX + 14
        x = min(max(x, screenFrame.minX + margin), screenFrame.maxX - width - margin)
        var y = headAnchor.maxY + 4
        y = min(max(y, screenFrame.minY + margin), screenFrame.maxY - height - margin)

        return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }
}

private struct CompanionWhisperBubbleView: View {
    @Bindable var state: CompanionWhisperState
    let onTap: () -> Void
    let onDismiss: () -> Void
    let onHoverChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let whisper = state.whisper {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [GlassTokens.softLilac, GlassTokens.primaryPurple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 7, height: 7)
                            .padding(.top, 5)
                            .shadow(color: GlassTokens.primaryPurple.opacity(0.65), radius: 3)

                        Text(whisper.message)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.94) : Color.primary.opacity(0.90))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)

                        if state.isHovered {
                            Button(action: onDismiss) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(4)
                                    .background(GlassTokens.primaryPurple.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity)
                        }
                    }

                    if let source = whisper.sourceLabel, whisper.targetBundleID != nil {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 9, weight: .medium))
                            Text("\(source) · 点击切回窗口")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.85 : 0.95))
                        .padding(.leading, 15)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: colorScheme == .dark
                                            ? [Color(red: 0.16, green: 0.11, blue: 0.28).opacity(0.68), Color(red: 0.10, green: 0.08, blue: 0.20).opacity(0.76)]
                                            : [Color(red: 0.96, green: 0.94, blue: 1.0).opacity(0.84), Color(red: 0.92, green: 0.88, blue: 0.99).opacity(0.78)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            GlassTokens.softLilac.opacity(state.isHovered ? 0.65 : 0.42),
                                            GlassTokens.primaryPurple.opacity(0.22)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.85
                                )
                        }
                        .shadow(color: GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.34 : 0.16), radius: 14, y: 6)
                }
                .padding(.bottom, 8)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onTapGesture(perform: onTap)
                .onHover(perform: onHoverChange)
                .opacity(state.isVisible ? 1.0 : 0.0)
                .scaleEffect(state.isVisible ? 1.0 : 0.92, anchor: .bottomLeading)
                .offset(y: state.isVisible ? 0 : 6)

                // Soft floating whisper dot anchor pointing down toward Hiyori.
                Circle()
                    .fill(GlassTokens.softLilac.opacity(0.72))
                    .frame(width: 5, height: 5)
                    .padding(.leading, 22)
                    .padding(.bottom, 1)
                    .opacity(state.isVisible ? 0.9 : 0.0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(4)
    }
}
