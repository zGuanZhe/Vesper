import SwiftUI
import VesperCore

struct ComputerUseViewportCardView: View {
    @Bindable var coordinator: CardSessionCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isLive = coordinator.isComputerUseExecuting || coordinator.livePreview.isActiveSession
        let currentTitle = coordinator.activeToolActivity?.title
            ?? (isLive ? "正在同步操控画面…" : "最近一帧操控画面")
        let appBadge = coordinator.livePreview.targetAppName ?? "桌面操控"
        let stepCount = coordinator.messages.last(where: { $0.role == .assistant })?.toolSteps.count ?? 0
        let frame = coordinator.livePreview.latestFrame

        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if isLive {
                    BreathingDotsView()
                } else {
                    Image(systemName: "pip.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(GlassTokens.softLilac)
                }

                Text(appBadge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(GlassTokens.softLilac)
                    .lineLimit(1)

                if stepCount > 0 {
                    Text("第 \(stepCount) 步")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                }

                Text(currentTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if frame != nil {
                    Button {
                        coordinator.livePreview.activateTargetApp()
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("切到被操控的应用窗口")

                    Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.showLivePreviewExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: coordinator.showLivePreviewExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(coordinator.showLivePreviewExpanded ? "收起操控小窗" : "展开操控小窗")
                }

                if coordinator.isStreaming {
                    Button {
                        withAnimation(GlassTokens.chipSpring) {
                            coordinator.stopStreaming()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text("停止")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(GlassTokens.stopPlum.opacity(0.88), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("立即中止桌面操控（Esc / ⌥D）")
                } else {
                    Button {
                        withAnimation(GlassTokens.chipSpring) {
                            coordinator.livePreview.clear()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 20, height: 20)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help("关闭操控小窗")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            if let frame, coordinator.showLivePreviewExpanded {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: frame)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 162)
                        .background(Color.black.opacity(colorScheme == .dark ? 0.32 : 0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(GlassTokens.softLilac.opacity(0.30), lineWidth: 0.55)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .onTapGesture {
                            coordinator.livePreview.activateTargetApp()
                        }
                        .help("点击切到被操控窗口")

                    if isLive {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(GlassTokens.orchidGlow)
                                .frame(width: 5.5, height: 5.5)
                            Text("LIVE")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.56), in: Capsule())
                        .padding(7)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .background(
            GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.15 : 0.09),
            in: RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                .strokeBorder(GlassTokens.softLilac.opacity(0.34), lineWidth: 0.6)
        }
    }
}

struct ManualTakeoverBarView: View {
    let onContinue: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.wave.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTokens.softLilac)
            Text("需要你手动确认或操作后继续")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: onContinue) {
                Text("已完成，继续")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(
                        GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.80 : 0.90),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.16 : 0.09),
            in: RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                .strokeBorder(GlassTokens.softLilac.opacity(0.34), lineWidth: 0.6)
        }
    }
}
