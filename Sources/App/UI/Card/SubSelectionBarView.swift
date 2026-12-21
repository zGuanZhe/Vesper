import SwiftUI
import GlintCore

struct SubSelectionBarView: View {
    let subSelection: SubSelection
    let namespace: Namespace.ID
    let onTranslate: () -> Void
    let onExplain: () -> Void
    let onClear: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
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
                .background(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16), in: Capsule())
                .overlay {
                    LiquidGlassRim(shape: Capsule())
                        .opacity(0.75)
                }
                .glassEffect(.clear.tint(Color.accentColor.opacity(0.28)), in: .capsule)
                .glassEffectID("subquote.chip", in: namespace)
                .glassEffectTransition(.materialize)

                Spacer(minLength: 2)

                Button(action: onTranslate) {
                    Label("翻译", systemImage: "character.bubble")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                }
                .buttonStyle(.plain)
                .background(Color.accentColor.opacity(colorScheme == .dark ? 0.40 : 0.78), in: Capsule())
                .overlay {
                    LiquidGlassRim(shape: Capsule())
                        .opacity(0.8)
                }
                .glassEffect(.clear.tint(Color.accentColor.opacity(0.50)).interactive(), in: .capsule)
                .glassEffectID("subquote.translate", in: namespace)
                .glassEffectTransition(.materialize)

                Button(action: onExplain) {
                    Label("解释", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                }
                .buttonStyle(.plain)
                .background(colorScheme == .dark ? Color.black.opacity(0.20) : Color.white.opacity(0.22), in: Capsule())
                .overlay {
                    LiquidGlassRim(shape: Capsule())
                        .opacity(0.8)
                }
                .glassEffect(.clear.interactive(), in: .capsule)
                .glassEffectID("subquote.explain", in: namespace)
                .glassEffectTransition(.materialize)
            }
        }
    }

    private var snippetPreview: String {
        subSelection.text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }
}
