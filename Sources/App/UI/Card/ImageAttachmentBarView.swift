import AppKit
import SwiftUI
import VesperCore

struct ImageAttachmentBarView: View {
    let attachment: ImageAttachment
    let activeVisionModel: String
    let isExtractingOCR: Bool
    let onExtractOCR: () -> Void
    let onClear: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        HStack(spacing: 9) {
            if let nsImage = NSImage(data: attachment.data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 58, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(attachment.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(attachment.resolutionText)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Text(activeVisionModel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Button(action: onExtractOCR) {
                HStack(spacing: 3.5) {
                    if isExtractingOCR {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac)
                    }
                    Text("识字")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.18 : 0.12),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.38), lineWidth: 0.6)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExtractingOCR)
            .help("从这张全屏截图中提取文字")

            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Circle())
            }
            .buttonStyle(.plain)
            .help("移除截图（Esc）")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            colorScheme == .dark ? Color.black.opacity(tuning.wellAlpha) : Color.white.opacity(tuning.wellAlpha),
            in: RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
        )
        .overlay {
            if tuning.controlBorderAlpha > 0.001 {
                RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.65), lineWidth: 0.55)
            }
        }
    }
}
