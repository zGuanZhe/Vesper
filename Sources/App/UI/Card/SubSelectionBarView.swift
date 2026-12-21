import SwiftUI
import GlintCore

struct SubSelectionBarView: View {
    let subSelection: SubSelection
    let defaultToBranch: Bool
    let namespace: Namespace.ID
    let onTranslate: () -> Void
    let onExplain: () -> Void
    let onAlternateAction: () -> Void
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
            HStack(spacing: 3.5) {
                Image(systemName: defaultToBranch ? "arrow.triangle.branch" : "character.bubble")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tuning.prominentSolidFill ? .white : GlassTokens.primaryBlue)
                Text("翻译")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tuning.prominentSolidFill ? .white : .primary)
            }
            .padding(.horizontal, 8.5)
            .frame(height: 25)
        }
        .buttonStyle(.plain)
        .background(
            GlassTokens.primaryBlue.opacity(
                tuning.prominentSolidFill
                    ? (colorScheme == .dark ? 0.48 : 0.80)
                    : (colorScheme == .dark ? 0.20 : 0.13)
            ),
            in: Capsule()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(GlassTokens.primaryBlue.opacity(colorScheme == .dark ? 0.42 : 0.30), lineWidth: 0.6)
            }
        }
        .help(defaultToBranch ? "在旁边新开分支窗口翻译选中片段" : "翻译选中片段")

        let explainBtn = Button(action: onExplain) {
            HStack(spacing: 3.5) {
                Image(systemName: defaultToBranch ? "arrow.triangle.branch" : "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(GlassTokens.branchViolet)
                Text("解释")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 8.5)
            .frame(height: 25)
        }
        .buttonStyle(.plain)
        .background(
            GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.18 : 0.11),
            in: Capsule()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Capsule().strokeBorder(GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.38 : 0.28), lineWidth: 0.6)
            }
        }
        .help(defaultToBranch ? "在旁边新开分支窗口解释选中片段" : "解释选中片段")

        let altBtn = Button(action: onAlternateAction) {
            Image(systemName: defaultToBranch ? "arrow.down" : "arrow.triangle.branch")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(defaultToBranch ? Color.secondary : GlassTokens.branchViolet)
                .frame(width: 25, height: 25)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(
            (defaultToBranch ? Color.primary : GlassTokens.branchViolet)
                .opacity(defaultToBranch ? (colorScheme == .dark ? 0.10 : 0.07) : (colorScheme == .dark ? 0.24 : 0.15)),
            in: Circle()
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 && !tuning.useInnerGlassButtons {
                Circle().strokeBorder(
                    (defaultToBranch ? Color.primary : GlassTokens.branchViolet)
                        .opacity(defaultToBranch ? 0.20 : (colorScheme == .dark ? 0.48 : 0.34)),
                    lineWidth: 0.6
                )
            }
        }
        .help(defaultToBranch ? "改为在当前对话中直接解释" : "改为在旁边新开分支窗口解释")

        GlassEffectContainer(spacing: 5) {
            HStack(spacing: 5) {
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
                    altBtn
                        .glassEffect(.clear.interactive(), in: .circle)
                        .glassEffectID("subquote.alt", in: namespace)
                        .glassEffectTransition(.materialize)
                } else {
                    translateBtn
                    explainBtn
                    altBtn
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
