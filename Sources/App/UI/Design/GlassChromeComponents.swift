import AppKit
import Combine
import SwiftUI

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct LiquidGlassRim<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        shape
            .strokeBorder(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [
                            Color.white.opacity(0.42),
                            Color.white.opacity(0.14),
                            Color.white.opacity(0.24)
                        ]
                        : [
                            Color.white.opacity(0.82),
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.48)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.8
            )
            .allowsHitTesting(false)
    }
}

struct GlassHeaderIconButton: View {
    let systemImage: String
    let helpText: String
    var isActive: Bool = false
    var tintColor: Color? = nil
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        let base = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background {
            Circle().fill(backgroundFill)
        }
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Circle().strokeBorder(borderColor, lineWidth: 0.6)
            }
        }
        .scaleEffect(isHovering ? 1.06 : 1.0)
        .animation(.spring(duration: 0.18, bounce: 0.22), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(helpText)

        if tuning.useInnerGlassButtons {
            base.glassEffect(glassStyle, in: .circle)
        } else {
            base
        }
    }

    private var glassStyle: Glass {
        if isActive {
            return .clear.tint((tintColor ?? Color.accentColor).opacity(0.45)).interactive()
        }
        return .clear.interactive()
    }

    private var backgroundFill: Color {
        if isActive {
            if tuning.prominentSolidFill {
                return (tintColor ?? Color.accentColor).opacity(colorScheme == .dark ? 0.50 : 0.72)
            }
            return Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovering ? 0.15 : 0.07)
        }
        return Color.black.opacity(isHovering ? 0.10 : 0.05)
    }

    private var borderColor: Color {
        let alpha = tuning.controlBorderAlpha
        return colorScheme == .dark ? Color.white.opacity(alpha) : Color.black.opacity(alpha * 0.7)
    }

    private var foreground: Color {
        if isActive {
            return colorScheme == .dark ? .white : (tuning.prominentSolidFill ? .white : .primary)
        }
        return isHovering ? .primary : .primary.opacity(0.84)
    }
}

struct GlassActionCapsuleButton: View {
    let title: String
    let systemImage: String
    var isProminent: Bool = false
    var isSuccess: Bool = false
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        let base = Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: isSuccess ? "checkmark" : systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(isSuccess ? "已复制" : title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundStyle)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .background {
            Capsule().fill(backgroundFill)
        }
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(borderColor, lineWidth: 0.65)
            }
        }
        .scaleEffect(isHovering ? 1.03 : 1.0)
        .animation(.spring(duration: 0.20, bounce: 0.2), value: isHovering)
        .animation(.spring(duration: 0.22, bounce: 0.18), value: isSuccess)
        .onHover { hovering in
            isHovering = hovering
        }

        if tuning.useInnerGlassButtons {
            base.glassEffect(glassStyle, in: .capsule)
        } else {
            base
        }
    }

    private var glassStyle: Glass {
        if isSuccess {
            return .clear.tint(Color.green.opacity(0.55)).interactive()
        }
        if isProminent && tuning.prominentSolidFill {
            return .clear.tint(Color.accentColor.opacity(0.52)).interactive()
        }
        return .clear.interactive()
    }

    private var backgroundFill: Color {
        if isSuccess {
            return Color.green.opacity(colorScheme == .dark ? 0.38 : 0.75)
        }
        if isProminent {
            if tuning.prominentSolidFill {
                return Color.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.50 : 0.40) : (isHovering ? 0.85 : 0.76))
            }
            return colorScheme == .dark
                ? Color.white.opacity(isHovering ? 0.24 : 0.17)
                : Color.black.opacity(isHovering ? 0.14 : 0.10)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovering ? 0.14 : 0.075)
        }
        return Color.black.opacity(isHovering ? 0.09 : 0.05)
    }

    private var borderColor: Color {
        let base = tuning.controlBorderAlpha + (isProminent ? 0.06 : 0.0)
        return colorScheme == .dark ? Color.white.opacity(base) : Color.black.opacity(base * 0.7)
    }

    private var foregroundStyle: Color {
        if isSuccess || (isProminent && tuning.prominentSolidFill) {
            return .white
        }
        return .primary
    }
}

struct BreathingDotsView: View {
    @State private var activeIndex = 0
    private let timer = Timer.publish(every: 0.36, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(Color.secondary)
                    .frame(width: 5, height: 5)
                    .opacity(activeIndex == idx ? 0.95 : 0.28)
                    .scaleEffect(activeIndex == idx ? 1.15 : 0.9)
                    .animation(.easeInOut(duration: 0.28), value: activeIndex)
            }
        }
        .onReceive(timer) { _ in
            activeIndex = (activeIndex + 1) % 3
        }
    }
}

struct CardPreferredHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = GlassTokens.minPanelHeight
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
