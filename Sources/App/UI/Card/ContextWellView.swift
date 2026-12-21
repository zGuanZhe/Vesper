import SwiftUI
import GlintCore

struct ContextWellView: View {
    let context: CapturedContext
    let isExpanded: Bool
    let isCopied: Bool
    let onToggleExpand: () -> Void
    let onCopy: () -> Void
    let onClear: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var measuredTextHeight: CGFloat = 42
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        if isExpanded {
            expandedCard
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
                    removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
                ))
        } else {
            collapsedPill
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity
                ))
        }
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Label(context.badgeLabel, systemImage: context.badgeSystemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)

                Spacer(minLength: 4)

                Button(action: onCopy) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isCopied ? .green : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 20, height: 20)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("复制原文（⌘⇧C）")

                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("清除上下文")
            }

            ScrollView(.vertical, showsIndicators: measuredTextHeight > GlassTokens.maxContextHeight) {
                Text(context.trimmedText)
                    .font(.system(size: 12.5, weight: .regular))
                    .lineSpacing(3.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { newHeight in
                        if newHeight > 1 {
                            measuredTextHeight = ceil(newHeight)
                        }
                    }
            }
            .frame(height: min(max(measuredTextHeight, 22), GlassTokens.maxContextHeight))
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background(wellBackground)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(
                    tuning.prominentSolidFill
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.78 : 0.68)
                        : Color.primary.opacity(colorScheme == .dark ? 0.34 : 0.25)
                )
                .frame(width: 2.5)
                .padding(.vertical, 8)
                .padding(.leading, 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous))
        .overlay {
            if tuning.controlBorderAlpha > 0.001 {
                RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark
                            ? Color.white.opacity(tuning.controlBorderAlpha * 0.65)
                            : Color.black.opacity(tuning.controlBorderAlpha * 0.5),
                        lineWidth: 0.55
                    )
            }
        }
    }

    private var collapsedPill: some View {
        Button(action: onToggleExpand) {
            HStack(spacing: 6) {
                Image(systemName: context.badgeSystemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(singleLinePreview)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(wellBackground)
            .clipShape(Capsule())
            .overlay {
                if tuning.controlBorderAlpha > 0.001 {
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(tuning.controlBorderAlpha * 0.65)
                                : Color.black.opacity(tuning.controlBorderAlpha * 0.5),
                            lineWidth: 0.55
                        )
                }
            }
        }
        .buttonStyle(.plain)
        .help("展开原文")
    }

    private var wellBackground: Color {
        let a = tuning.wellAlpha
        return colorScheme == .dark ? Color.black.opacity(a) : Color.white.opacity(a)
    }

    private var singleLinePreview: String {
        context.trimmedText
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }
}
