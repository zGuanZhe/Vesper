import SwiftUI
import GlintCore

struct SubSelectionBarView: View {
    let subSelection: SubSelection
    let namespace: Namespace.ID
    let onTranslate: () -> Void
    let onExplain: () -> Void
    let onClear: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        let chip = HStack(spacing: 5) {
            Image(systemName: "text.quote")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tuning.prominentSolidFill ? Color.accentColor : .secondary)
            Text(snippetPreview)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 26)
        .background(
            tuning.prominentSolidFill
                ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16)
                : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
            in: Capsule()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.7), lineWidth: 0.6)
            }
        }

        let translateBtn = Button(action: onTranslate) {
            Label("翻译", systemImage: "character.bubble")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tuning.prominentSolidFill ? .white : .primary)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 9)
                .frame(height: 26)
        }
        .buttonStyle(.plain)
        .background(
            tuning.prominentSolidFill
                ? Color.accentColor.opacity(colorScheme == .dark ? 0.44 : 0.78)
                : (colorScheme == .dark ? Color.white.opacity(0.17) : Color.black.opacity(0.10)),
            in: Capsule()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha), lineWidth: 0.6)
            }
        }

        let explainBtn = Button(action: onExplain) {
            Label("解释", systemImage: "sparkles")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 9)
                .frame(height: 26)
        }
        .buttonStyle(.plain)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
            in: Capsule()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.75), lineWidth: 0.6)
            }
        }

        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                if tuning.useInnerGlassButtons {
                    chip
                        .glassEffect(.clear, in: .capsule)
                        .glassEffectID("subquote.chip", in: namespace)
                        .glassEffectTransition(.materialize)
                } else {
                    chip
                }

                Spacer(minLength: 2)

                if tuning.useInnerGlassButtons {
                    translateBtn
                        .glassEffect(.clear.interactive(), in: .capsule)
                        .glassEffectID("subquote.translate", in: namespace)
                        .glassEffectTransition(.materialize)
                    explainBtn
                        .glassEffect(.clear.interactive(), in: .capsule)
                        .glassEffectID("subquote.explain", in: namespace)
                        .glassEffectTransition(.materialize)
                } else {
                    translateBtn
                    explainBtn
                }
            }
        }
    }

    private var snippetPreview: String {
        subSelection.text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }
}
