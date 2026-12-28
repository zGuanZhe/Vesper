import SwiftUI
import VesperCore

/// Row 1: full-width IME composer + `[Branch?] [Voice Mic] [Send/Stop]`.
/// Row 2: visual & desktop tool strip (`AutoScreen` · `OCR` · `Video` · `ScreenCanvas` · `SnipPin`).
struct CardComposerBarView: View {
    @Bindable var coordinator: CardSessionCoordinator
    @Binding var composerHeight: CGFloat
    let glassNS: Namespace.ID

    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: 6) {
                IMEComposerTextView(
                    text: $coordinator.composerText,
                    placeholder: composerPlaceholder,
                    onSubmit: {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendComposerQuestion()
                        }
                    },
                    onBranchSubmit: {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendBranchFromComposer()
                        }
                    },
                    focusWindowID: coordinator.windowID,
                    measuredHeight: $composerHeight
                )
                .frame(height: composerHeight)
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color(red: 0.08, green: 0.06, blue: 0.15).opacity(coordinator.isWindowFocused ? 0.30 : 0.22)
                                : Color.white.opacity(coordinator.isWindowFocused ? 0.46 : 0.34)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .onTapGesture {
                            coordinator.emitWindow(.focusComposer)
                        }
                        .animation(.easeOut(duration: 0.20), value: coordinator.isWindowFocused)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: composerStrokeColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.65
                        )
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.20), value: coordinator.isWindowFocused)
                }

                composerActionCluster
                    .padding(.bottom, 2)
            }

            composerCapabilityRow
        }
    }

    private var composerStrokeColors: [Color] {
        if coordinator.isWindowFocused {
            return colorScheme == .dark
                ? [Color.white.opacity(0.26), GlassTokens.softLilac.opacity(0.32), GlassTokens.softLilac.opacity(0.16)]
                : [Color.white.opacity(0.84), GlassTokens.softLilac.opacity(0.36)]
        }
        return colorScheme == .dark
            ? [Color.white.opacity(0.14), GlassTokens.softLilac.opacity(0.12)]
            : [Color.white.opacity(0.56), GlassTokens.softLilac.opacity(0.18)]
    }

    // MARK: - Row 1 Action Cluster ([Branch?] [Voice Mic] [Send / Stop])

    @ViewBuilder
    private var composerActionCluster: some View {
        GlassEffectContainer(spacing: 5) {
            HStack(spacing: 5) {
                if coordinator.showBranchButton {
                    branchActionButton
                }

                voiceInputButton

                if coordinator.isStreaming {
                    stopActionButton
                } else {
                    sendActionButton
                }
            }
        }
    }

    @ViewBuilder
    private var branchActionButton: some View {
        let canBranch = coordinator.canTriggerBranch
        let branchFill: Color = canBranch
            ? GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.36 : 0.24)
            : GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.10 : 0.06)

        let btn = Button {
            withAnimation(GlassTokens.morphSpring) {
                coordinator.sendBranchFromComposer()
            }
        } label: {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(
                    canBranch
                        ? (colorScheme == .dark ? Color.white : GlassTokens.branchViolet)
                        : GlassTokens.branchViolet.opacity(0.42)
                )
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!canBranch)
        .background(branchFill, in: Circle())
        .help(
            coordinator.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && coordinator.subSelection != nil
                ? "在旁边新开分支窗口解释选中概念（⌘↵）"
                : "在旁边新开分支窗口发送（⌘↵）"
        )

        if tuning.useInnerGlassButtons {
            btn
                .glassEffect(
                    canBranch ? .clear.tint(GlassTokens.branchViolet.opacity(0.45)).interactive() : .clear,
                    in: .circle
                )
                .glassEffectID("composer.branch", in: glassNS)
                .glassEffectTransition(.materialize)
        } else {
            btn
                .overlay {
                    Circle().strokeBorder(
                        GlassTokens.softLilac.opacity(canBranch ? (colorScheme == .dark ? 0.55 : 0.42) : 0.20),
                        lineWidth: 0.65
                    )
                }
                .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var voiceInputButton: some View {
        let isListening = coordinator.speechInput.isListening
        let activeFill = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.74 : 0.88)
        let idleFill = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.11 : 0.08)

        let btn = Button {
            coordinator.toggleVoiceDictation()
        } label: {
            Image(systemName: isListening ? "waveform" : "mic")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(
                    isListening
                        ? Color.white
                        : GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.90 : 0.95)
                )
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(isListening ? activeFill : idleFill, in: Circle())
        .help(
            coordinator.speechInput.statusMessage
                ?? (isListening ? "正在听写（点击停止）" : "语音输入")
        )

        if tuning.useInnerGlassButtons {
            btn
                .glassEffect(
                    isListening ? .clear.tint(GlassTokens.primaryPurple.opacity(0.65)).interactive() : .clear,
                    in: .circle
                )
                .glassEffectID("composer.voice", in: glassNS)
        } else {
            btn.overlay { circleRim(isActive: isListening) }
        }
    }

    @ViewBuilder
    private var stopActionButton: some View {
        let btn = Button {
            withAnimation(GlassTokens.chipSpring) {
                coordinator.stopStreaming()
            }
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(GlassTokens.stopPlum.opacity(0.86), in: Circle())
        .help("停止生成（Esc）")

        if tuning.useInnerGlassButtons {
            btn
                .glassEffect(.clear.tint(GlassTokens.stopPlum.opacity(0.65)).interactive(), in: .circle)
                .glassEffectID("composer.action", in: glassNS)
        } else {
            btn.overlay {
                Circle().strokeBorder(GlassTokens.softLilac.opacity(0.60), lineWidth: 0.65)
            }
        }
    }

    @ViewBuilder
    private var sendActionButton: some View {
        let canSend = coordinator.canSendInCurrent
        let activeFill = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.74 : 0.88)
        let idleFill = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.11 : 0.08)

        let btn = Button {
            withAnimation(GlassTokens.morphSpring) {
                coordinator.sendComposerQuestion()
            }
        } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(canSend ? Color.white : GlassTokens.softLilac.opacity(0.72))
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .background(canSend ? activeFill : idleFill, in: Circle())
        .help("发送消息（↵）")

        if tuning.useInnerGlassButtons {
            btn
                .glassEffect(
                    canSend ? .clear.tint(GlassTokens.primaryPurple.opacity(0.65)).interactive() : .clear,
                    in: .circle
                )
                .glassEffectID("composer.action", in: glassNS)
        } else {
            btn.overlay { circleRim(isActive: canSend) }
        }
    }

    // MARK: - Row 2 Visual & Desktop Tool Strip

    private var composerCapabilityRow: some View {
        let screenActive = coordinator.isAutoScreenCaptureEnabled || coordinator.pendingImage != nil

        return HStack(spacing: 6) {
            composerToolButton(
                systemImage: screenActive ? "camera.viewfinder" : "viewfinder",
                isActive: screenActive,
                isLoading: coordinator.isCapturingFullScreen,
                isDisabled: coordinator.isCapturingFullScreen,
                helpText: screenActive ? "关闭自动识屏（⌘I）" : "自动识屏（⌘I）"
            ) {
                withAnimation(GlassTokens.chipSpring) {
                    coordinator.toggleAutoScreenCapture()
                }
            }

            composerToolButton(
                systemImage: "text.viewfinder",
                isActive: coordinator.isRecognizingOCR,
                isLoading: coordinator.isRecognizingOCR,
                isDisabled: coordinator.isRecognizingOCR || coordinator.isCapturingFullScreen,
                helpText: "截图识字（⌥S）"
            ) {
                coordinator.emitWindow(.captureOCR)
            }

            composerToolButton(
                systemImage: "play.rectangle",
                isActive: false,
                isLoading: coordinator.isFetchingVideo,
                isDisabled: coordinator.isStreaming || coordinator.isFetchingVideo || coordinator.isCapturingFullScreen,
                helpText: "总结当前视频"
            ) {
                withAnimation(GlassTokens.morphSpring) {
                    coordinator.summarizeCurrentVideo()
                }
            }

            if !coordinator.isBranchWindow {
                composerToolButton(
                    systemImage: "scribble.variable",
                    isActive: false,
                    isLoading: false,
                    isDisabled: false,
                    helpText: "屏上画板（⌥W）"
                ) {
                    coordinator.emitWindow(.toggleScreenCanvas)
                }

                composerToolButton(
                    systemImage: "pin",
                    isActive: false,
                    isLoading: false,
                    isDisabled: false,
                    helpText: "桌面贴图（⌥P）"
                ) {
                    coordinator.emitWindow(.snipToPin)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func composerToolButton(
        systemImage: String,
        isActive: Bool,
        isLoading: Bool,
        isDisabled: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(isActive ? Color.white : GlassTokens.softLilac)
                        .scaleEffect(0.82)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(
                            isActive
                                ? Color.white
                                : GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.90 : 0.95)
                        )
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .background(
            isActive
                ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.72 : 0.88)
                : GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.11 : 0.08),
            in: Circle()
        )
        .overlay { circleRim(isActive: isActive) }
        .opacity(isDisabled ? 0.52 : 1.0)
        .help(helpText)
    }

    private func circleRim(isActive: Bool) -> some View {
        Circle().strokeBorder(
            LinearGradient(
                colors: isActive
                    ? [Color.white.opacity(0.55), GlassTokens.softLilac.opacity(0.68)]
                    : (colorScheme == .dark
                        ? [Color.white.opacity(0.22), GlassTokens.softLilac.opacity(0.16)]
                        : [Color.white.opacity(0.70), GlassTokens.softLilac.opacity(0.24)]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            lineWidth: 0.6
        )
    }

    private var composerPlaceholder: String {
        if coordinator.isAutoScreenCaptureEnabled {
            return "发送时将附带当前画面…"
        }
        if coordinator.pendingImage != nil {
            return "针对截图提问，回车直接分析…"
        }
        if coordinator.subSelection != nil {
            return "针对选中片段追问…"
        }
        if !coordinator.messages.isEmpty {
            return "继续和 \(coordinator.assistantDisplayName) 聊…"
        }
        if coordinator.context != nil {
            return "针对这段内容提问…"
        }
        if coordinator.sessionBackend == .antigravity {
            return coordinator.externalSessionID != nil
                ? "继续追问，或告诉 Hiyori 下一步…"
                : "告诉 Hiyori 要做什么…"
        }
        return "和 \(coordinator.assistantDisplayName) 说点什么…"
    }
}
