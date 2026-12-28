import AppKit
import ApplicationServices
import SwiftUI
import VesperCore

struct OCRLoadingBannerView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
                .tint(GlassTokens.primaryPurple)
            Text("正在识别屏幕文字…")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(
            colorScheme == .dark ? Color.black.opacity(tuning.wellAlpha) : Color.white.opacity(tuning.wellAlpha),
            in: RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                .strokeBorder(GlassTokens.softLilac.opacity(0.24), lineWidth: 0.55)
        }
    }
}

struct AutoScreenStatusBarView: View {
    let visionModelDisplay: String
    let onDisable: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTokens.primaryPurple)
            Text("自动识屏已开启 · 发送时自动附带当前画面")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(visionModelDisplay)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(GlassTokens.softLilac)
                .lineLimit(1)
            Button(action: onDisable) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(GlassTokens.primaryPurple.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .help("关闭自动识屏（⌘I）")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.18 : 0.11),
            in: RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                .strokeBorder(GlassTokens.softLilac.opacity(0.36), lineWidth: 0.6)
        }
    }
}

struct AccessibilityHintBarView: View {
    @Binding var dismissed: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if !AXIsProcessTrusted() && !dismissed {
            HStack(spacing: 6) {
                Button {
                    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                    AXIsProcessTrustedWithOptions(options)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.raised.app.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac)
                        Text("授予辅助功能权限可自动捕获划词 · 去授权")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(GlassTokens.chipSpring) {
                        dismissed = true
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.08),
                in: RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                    .strokeBorder(GlassTokens.softLilac.opacity(0.28), lineWidth: 0.55)
            }
        }
    }
}

struct CardActionPillBarView: View {
    @Bindable var coordinator: CardSessionCoordinator

    var body: some View {
        GlassEffectContainer(spacing: 7) {
            HStack(spacing: 7) {
                ForEach(coordinator.availableActions, id: \.id) { action in
                    GlassActionCapsuleButton(
                        title: action.title,
                        systemImage: action.systemImage,
                        tone: tone(for: action.id),
                        isSuccess: coordinator.copiedFeedbackID == action.id
                    ) {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.triggerAction(action)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func tone(for actionID: String) -> ActionSemanticTone {
        switch actionID {
        case BuiltinActions.summarizeVideo.id: return .explainViolet
        case BuiltinActions.translate.id: return .primaryBlue
        case BuiltinActions.explain.id: return .explainViolet
        case BuiltinActions.copy.id: return .copyMint
        default: return .neutral
        }
    }
}

struct InheritedHistoryPillView: View {
    let branch: BranchMetadata
    @Binding var isExpanded: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(GlassTokens.morphSpring) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(GlassTokens.softLilac)
                    Text("继承父对话 · \(branch.inheritedTurnCount) 轮上下文")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(
                    GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.12 : 0.08),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.24), lineWidth: 0.55)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(branch.inheritedMessages) { msg in
                            HStack(alignment: .top, spacing: 6) {
                                Text(msg.role == .user ? "问" : "答")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(GlassTokens.softLilac)
                                    .frame(width: 16, alignment: .leading)
                                Text(msg.displayText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(9)
                }
                .frame(maxHeight: 130)
                .background(
                    GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.10 : 0.06),
                    in: RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                        .strokeBorder(GlassTokens.softLilac.opacity(0.24), lineWidth: 0.55)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }
}
