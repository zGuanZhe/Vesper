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
                            Color(red: 0.86, green: 0.76, blue: 1.0).opacity(0.46),
                            Color(red: 0.68, green: 0.52, blue: 1.0).opacity(0.16),
                            Color(red: 0.80, green: 0.68, blue: 1.0).opacity(0.28)
                        ]
                        : [
                            Color(red: 0.95, green: 0.90, blue: 1.0).opacity(0.90),
                            Color(red: 0.66, green: 0.48, blue: 0.98).opacity(0.26),
                            Color(red: 0.82, green: 0.70, blue: 1.0).opacity(0.50)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
            .allowsHitTesting(false)
    }
}

enum ActionSemanticTone {
    case primaryBlue
    case explainViolet
    case copyMint
    case neutral

    var accentColor: Color {
        switch self {
        case .primaryBlue: return GlassTokens.primaryBlue
        case .explainViolet: return GlassTokens.branchViolet
        case .copyMint: return GlassTokens.copyMint
        case .neutral: return .primary
        }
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 23, height: 23)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background {
            Circle().fill(backgroundFill)
        }
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Circle().strokeBorder(borderGradient, lineWidth: 0.6)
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

    private var activeTint: Color {
        tintColor ?? GlassTokens.orchidGlow
    }

    private var glassStyle: Glass {
        if isActive {
            return .clear.tint(activeTint.opacity(0.45)).interactive()
        }
        return .clear.interactive()
    }

    private var backgroundFill: Color {
        if isActive {
            return activeTint.opacity(colorScheme == .dark ? 0.32 : 0.22)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHovering ? 0.16 : 0.08)
        }
        return Color.black.opacity(isHovering ? 0.10 : 0.05)
    }

    private var borderGradient: LinearGradient {
        if isActive {
            return LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.42 : 0.65),
                    activeTint.opacity(colorScheme == .dark ? 0.55 : 0.45)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        let alpha = tuning.controlBorderAlpha
        return LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(alpha * 1.65), Color.white.opacity(alpha * 0.55)]
                : [Color.white.opacity(0.68), Color.black.opacity(alpha * 0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var foreground: Color {
        if isActive {
            return activeTint
        }
        return isHovering ? .primary : .primary.opacity(0.82)
    }
}

struct GlassActionCapsuleButton: View {
    let title: String
    let systemImage: String
    var tone: ActionSemanticTone = .neutral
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
                    .foregroundStyle(iconStyle)
                    .contentTransition(.symbolEffect(.replace))
                Text(isSuccess ? "已复制" : title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(textStyle)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10.5)
            .frame(height: 26)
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
            return .clear.tint(GlassTokens.softLilac.opacity(0.55)).interactive()
        }
        switch tone {
        case .primaryBlue, .explainViolet:
            return .clear.tint(tone.accentColor.opacity(tuning.prominentSolidFill ? 0.50 : 0.24)).interactive()
        case .copyMint, .neutral:
            return .clear.interactive()
        }
    }

    private var backgroundFill: Color {
        if isSuccess {
            return GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.42 : 0.78)
        }
        switch tone {
        case .primaryBlue:
            if tuning.prominentSolidFill {
                return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.52 : 0.42) : (isHovering ? 0.86 : 0.76))
            }
            return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.28 : 0.20) : (isHovering ? 0.20 : 0.13))
        case .explainViolet:
            return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.26 : 0.18) : (isHovering ? 0.18 : 0.11))
        case .copyMint:
            return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.20 : 0.11) : (isHovering ? 0.15 : 0.08))
        case .neutral:
            return colorScheme == .dark
                ? Color.white.opacity(isHovering ? 0.14 : 0.075)
                : Color.black.opacity(isHovering ? 0.09 : 0.05)
        }
    }

    private var borderColor: Color {
        if isSuccess {
            return GlassTokens.softLilac.opacity(0.60)
        }
        switch tone {
        case .primaryBlue, .explainViolet:
            return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.55 : 0.38) : 0.32)
        case .copyMint:
            return tone.accentColor.opacity(colorScheme == .dark ? (isHovering ? 0.42 : 0.26) : 0.24)
        case .neutral:
            let alpha = tuning.controlBorderAlpha
            return colorScheme == .dark ? Color.white.opacity(alpha) : Color.black.opacity(alpha * 0.7)
        }
    }

    private var iconStyle: Color {
        if isSuccess { return .white }
        if tone == .primaryBlue && tuning.prominentSolidFill { return .white }
        switch tone {
        case .primaryBlue, .explainViolet, .copyMint:
            return tone.accentColor
        case .neutral:
            return .primary
        }
    }

    private var textStyle: Color {
        if isSuccess || (tone == .primaryBlue && tuning.prominentSolidFill) {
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
                    .fill(GlassTokens.softLilac)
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
