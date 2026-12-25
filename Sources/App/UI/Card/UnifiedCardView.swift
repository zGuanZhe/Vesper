import AppKit
import ApplicationServices
import SwiftUI
import VesperCore

struct UnifiedCardView: View {
    @Bindable var coordinator: CardSessionCoordinator
    let onPreferredHeightChange: (CGFloat) -> Void
    let onLayoutModeChange: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @Namespace private var glassNS
    @State private var composerHeight: CGFloat = IMEComposerTextView.minHeight
    @State private var showHistoryPopover = false
    @State private var dismissedAccessibilityHint = false
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            VStack(alignment: .leading, spacing: 8) {
                if let branch = coordinator.branchMetadata, branch.inheritedTurnCount > 0 {
                    inheritedHistoryPill(branch)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if coordinator.isRecognizingOCR {
                    ocrLoadingState
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if let context = coordinator.context,
                          (coordinator.branchMetadata?.inheritedTurnCount ?? 0) == 0 {
                    ContextWellView(
                        context: context,
                        isExpanded: coordinator.isContextExpanded,
                        isCopied: coordinator.copiedFeedbackID == "context.copy",
                        onToggleExpand: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.isContextExpanded.toggle()
                            }
                        },
                        onCopy: {
                            coordinator.copyToPasteboard(context.trimmedText, feedbackKey: "context.copy")
                        },
                        onClear: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.clearContext()
                            }
                        }
                    )
                }

                if coordinator.messages.isEmpty && !coordinator.isRecognizingOCR {
                    if coordinator.context != nil {
                        actionPillBar
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if coordinator.pendingImage == nil && !coordinator.isAutoScreenCaptureEnabled {
                        readyHintBar
                            .transition(.opacity)
                    }
                }

                if !coordinator.messages.isEmpty {
                    ConversationFeedView(
                        messages: coordinator.messages,
                        assistantDisplayName: coordinator.assistantDisplayName,
                        copiedFeedbackID: coordinator.copiedFeedbackID,
                        onCopyMessage: { msg in
                            coordinator.copyToPasteboard(msg.displayText, feedbackKey: msg.id.uuidString)
                        },
                        onRetry: {
                            coordinator.retryLastTurn()
                        }
                    )
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                if let error = coordinator.errorMessage, coordinator.messages.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(GlassTokens.orchidGlow)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassTokens.stopPlum.opacity(colorScheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let pendingImage = coordinator.pendingImage {
                    ImageAttachmentBarView(
                        attachment: pendingImage,
                        activeVisionModel: coordinator.activeVisionModelDisplay,
                        isExtractingOCR: coordinator.isExtractingAttachmentOCR,
                        onExtractOCR: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.extractOCRFromPendingImage()
                            }
                        },
                        onClear: {
                            withAnimation(GlassTokens.chipSpring) {
                                coordinator.clearPendingImage()
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
                } else if coordinator.isAutoScreenCaptureEnabled {
                    autoScreenStatusBar
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
                }

                if let subSelection = coordinator.subSelection {
                    let branchByDefault = coordinator.shouldBranchSubSelectionByDefault
                    SubSelectionBarView(
                        subSelection: subSelection,
                        defaultToBranch: branchByDefault,
                        namespace: glassNS,
                        onTranslate: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.branchTranslateSubSelection()
                                } else {
                                    coordinator.triggerAction(BuiltinActions.translate)
                                }
                            }
                        },
                        onExplain: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.branchExplainSubSelection()
                                } else {
                                    coordinator.triggerAction(BuiltinActions.explain)
                                }
                            }
                        },
                        onAlternateAction: {
                            withAnimation(GlassTokens.morphSpring) {
                                if branchByDefault {
                                    coordinator.triggerAction(BuiltinActions.explain)
                                } else {
                                    coordinator.branchExplainSubSelection()
                                }
                            }
                        },
                        onClear: {
                            withAnimation(GlassTokens.chipSpring) {
                                coordinator.clearSubSelection()
                            }
                        }
                    )
                }

                composerBar
            }
            .padding(.horizontal, GlassTokens.cardPadding)
            .padding(.bottom, GlassTokens.cardPadding)
            .animation(GlassTokens.morphSpring, value: coordinator.phase)
            .animation(GlassTokens.morphSpring, value: coordinator.context?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.subSelection?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.pendingImage?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.isAutoScreenCaptureEnabled)
            .animation(GlassTokens.morphSpring, value: coordinator.isContextExpanded)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .top)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: CGFloat(tuning.cornerRadius), style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(red: 0.14, green: 0.09, blue: 0.24).opacity(tuning.scrimAlpha)
                            : Color(red: 0.97, green: 0.94, blue: 1.0).opacity(tuning.scrimAlpha)
                    )
                GeometryReader { geo in
                    Color.clear
                        .preference(key: CardPreferredHeightKey.self, value: geo.size.height)
                }
            }
        }
        .overlay {
            if tuning.showCustomRim {
                LiquidGlassRim(shape: RoundedRectangle(cornerRadius: CGFloat(tuning.cornerRadius), style: .continuous))
            }
        }
        .onPreferenceChange(CardPreferredHeightKey.self) { height in
            onPreferredHeightChange(height)
        }
        .onChange(of: coordinator.phase) { _, _ in
            onLayoutModeChange()
        }
        .onChange(of: coordinator.composerText) { oldVal, newVal in
            if oldVal.isEmpty && !newVal.isEmpty && !coordinator.speechInput.isListening {
                coordinator.onBargeIn?()
            }
        }
    }

    // MARK: - Header (Purple Chat Box Bar + Model Switcher + History)

    private var headerBar: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    if let branch = coordinator.branchMetadata {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GlassTokens.softLilac)
                            Text(branch.badgeTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(
                            GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.28 : 0.16),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.40), lineWidth: 0.55)
                        }

                        if let label = branch.anchorLabel, !label.isEmpty {
                            Text(label.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.primaryPurple)
                        Text(coordinator.assistantDisplayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .allowsHitTesting(false)

                if coordinator.branchMetadata == nil {
                    modelQuickSwitcher
                }

                Spacer(minLength: 4)

                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        if !coordinator.isBranchWindow {
                            let ttsOn = coordinator.settingsStore.settings.ttsBackend != .off
                            GlassHeaderIconButton(
                                systemImage: ttsOn ? "speaker.wave.2.fill" : "speaker.slash",
                                helpText: ttsOn ? "语音播报已开启（点击静音）" : "语音播报已静音（点击开启轻声播报）",
                                isActive: ttsOn,
                                tintColor: GlassTokens.primaryPurple
                            ) {
                                coordinator.toggleCompanionTTSMute()
                            }
                        }

                        if !coordinator.recentSessions.isEmpty && !coordinator.isBranchWindow {
                            GlassHeaderIconButton(
                                systemImage: "clock.arrow.circlepath",
                                helpText: "会话管理（搜索 / 恢复 / 置顶 / 导出）",
                                isActive: showHistoryPopover,
                                tintColor: GlassTokens.primaryPurple
                            ) {
                                showHistoryPopover.toggle()
                            }
                            .popover(isPresented: $showHistoryPopover, arrowEdge: .top) {
                                SessionHistoryPopoverView(
                                    sessions: coordinator.recentSessions,
                                    activeSessionID: coordinator.sessionID,
                                    copiedFeedbackID: coordinator.copiedFeedbackID,
                                    onSelect: { session in
                                        showHistoryPopover = false
                                        withAnimation(GlassTokens.morphSpring) {
                                            coordinator.loadSession(session)
                                        }
                                    },
                                    onTogglePin: { session in
                                        coordinator.togglePinSession(session)
                                    },
                                    onExportMarkdown: { session in
                                        coordinator.copySessionMarkdown(session)
                                    },
                                    onArchiveObsidian: { session in
                                        coordinator.archiveSessionToObsidian(session)
                                    },
                                    onDelete: { id in
                                        coordinator.deleteSession(id: id)
                                    },
                                    onClearUnpinned: {
                                        coordinator.clearUnpinnedSessions()
                                    }
                                )
                            }
                        }

                        if !coordinator.messages.isEmpty {
                            GlassHeaderIconButton(
                                systemImage: coordinator.copiedFeedbackID == "header.archive" ? "checkmark" : "archivebox",
                                helpText: "一键归档当前对话到 Obsidian",
                                isActive: coordinator.copiedFeedbackID == "header.archive",
                                tintColor: GlassTokens.orchidGlow
                            ) {
                                coordinator.archiveCurrentSessionToObsidian()
                            }

                            GlassHeaderIconButton(
                                systemImage: coordinator.copiedFeedbackID == "header.export" ? "checkmark" : "square.and.arrow.up",
                                helpText: "复制当前对话为 Markdown",
                                isActive: coordinator.copiedFeedbackID == "header.export",
                                tintColor: GlassTokens.softLilac
                            ) {
                                coordinator.exportCurrentSessionMarkdown()
                            }
                        }

                        if coordinator.hasActiveContent {
                            GlassHeaderIconButton(
                                systemImage: "square.and.pencil",
                                helpText: "新对话（⌘N）"
                            ) {
                                withAnimation(GlassTokens.morphSpring) {
                                    coordinator.startNewConversation()
                                }
                            }
                        }

                        GlassHeaderIconButton(
                            systemImage: coordinator.isPinned ? "pin.fill" : "pin",
                            helpText: "置顶保持（⌘P）",
                            isActive: coordinator.isPinned,
                            tintColor: GlassTokens.orchidGlow
                        ) {
                            coordinator.togglePin()
                        }

                        GlassHeaderIconButton(
                            systemImage: "gearshape",
                            helpText: "设置（⌘,）",
                            action: onOpenSettings
                        )

                        GlassHeaderIconButton(
                            systemImage: "xmark",
                            helpText: "关闭（Esc）",
                            action: onClose
                        )
                    }
                }
            }
            .padding(.horizontal, GlassTokens.cardPadding)
        }
        .frame(height: GlassTokens.headerHeight)
    }

    private var modelQuickSwitcher: some View {
        Menu {
            Section("对话引擎") {
                ForEach(ChatBackendKind.allCases) { kind in
                    Button {
                        coordinator.switchBackend(kind)
                    } label: {
                        if coordinator.sessionBackend == kind {
                            Label(kind.displayName, systemImage: "checkmark")
                        } else {
                            Text(kind.displayName)
                        }
                    }
                }
            }

            Section(coordinator.sessionBackend == .antigravity ? "Antigravity 模型" : "网关模型") {
                ForEach(coordinator.quickSwitchModels, id: \.self) { modelID in
                    Button {
                        coordinator.selectModel(modelID)
                    } label: {
                        if modelID == coordinator.activeModelDisplay {
                            Label(modelID, systemImage: "checkmark")
                        } else {
                            Text(modelID)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                if coordinator.sessionBackend == .antigravity {
                    Circle()
                        .fill(GlassTokens.primaryPurple)
                        .frame(width: 5, height: 5)
                }
                Text(coordinator.activeModelDisplay)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTokens.softLilac.opacity(0.85))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                GlassTokens.primaryPurple.opacity(
                    coordinator.sessionBackend == .antigravity
                        ? (colorScheme == .dark ? 0.24 : 0.16)
                        : (colorScheme == .dark ? 0.14 : 0.10)
                ),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    GlassTokens.softLilac.opacity(coordinator.sessionBackend == .antigravity ? 0.45 : 0.24),
                    lineWidth: 0.55
                )
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: 112, alignment: .leading)
        .help("切换对话引擎（极速网关 / Antigravity）与模型")
    }

    // MARK: - Status & Hints

    private var ocrLoadingState: some View {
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

    private var autoScreenStatusBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTokens.primaryPurple)
            Text("自动识屏已开启 · 发送时自动附带当前画面")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(coordinator.activeVisionModelDisplay)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(GlassTokens.softLilac)
                .lineLimit(1)
            Button {
                withAnimation(GlassTokens.chipSpring) {
                    coordinator.toggleAutoScreenCapture()
                }
            } label: {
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

    private var readyHintBar: some View {
        let trusted = AXIsProcessTrusted()
        return Group {
            if !trusted && !dismissedAccessibilityHint {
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
                            dismissedAccessibilityHint = true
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
                .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                        .strokeBorder(GlassTokens.softLilac.opacity(0.28), lineWidth: 0.55)
                }
            }
        }
    }

    private var actionPillBar: some View {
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

    // MARK: - Composer Bar (Persistent Live-Screen Toggle + Purple Chat Input)

    private var composerBar: some View {
        let screenActive = coordinator.isAutoScreenCaptureEnabled || coordinator.pendingImage != nil
        return HStack(alignment: .bottom, spacing: 6) {
            Button {
                withAnimation(GlassTokens.chipSpring) {
                    coordinator.toggleAutoScreenCapture()
                }
            } label: {
                Group {
                    if coordinator.isCapturingFullScreen {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(GlassTokens.softLilac)
                    } else {
                        Image(systemName: screenActive ? "camera.viewfinder" : "viewfinder")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(
                                screenActive
                                    ? Color.white
                                    : GlassTokens.softLilac.opacity(0.85)
                            )
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isCapturingFullScreen)
            .background(
                screenActive
                    ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.68 : 0.85)
                    : GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.09),
                in: Circle()
            )
            .overlay {
                Circle().strokeBorder(
                    screenActive
                        ? GlassTokens.softLilac.opacity(0.75)
                        : GlassTokens.softLilac.opacity(0.28),
                    lineWidth: 0.65
                )
            }
            .padding(.bottom, 2)
            .help(screenActive ? "自动识屏已开启（点击关闭 · ⌘I）" : "开启自动识屏：发送消息默认附加当前屏幕截图（⌘I）")

            Button {
                withAnimation(GlassTokens.morphSpring) {
                    coordinator.summarizeCurrentVideo()
                }
            } label: {
                Group {
                    if coordinator.isFetchingVideo {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(GlassTokens.softLilac)
                    } else {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac.opacity(0.88))
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isStreaming || coordinator.isFetchingVideo || coordinator.isCapturingFullScreen)
            .background(
                GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.09),
                in: Circle()
            )
            .overlay {
                Circle().strokeBorder(
                    GlassTokens.softLilac.opacity(0.28),
                    lineWidth: 0.65
                )
            }
            .padding(.bottom, 2)
            .help("看视频并总结（支持 MoonDigest 复制 Markdown、写入 Obsidian 或 MCP 直连）")

            let isListening = coordinator.speechInput.isListening
            Button {
                coordinator.toggleVoiceDictation()
            } label: {
                Image(systemName: isListening ? "waveform" : "mic")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isListening ? Color.white : GlassTokens.softLilac.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .background(
                isListening
                    ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.78 : 0.90)
                    : GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.09),
                in: Circle()
            )
            .overlay {
                Circle().strokeBorder(
                    isListening
                        ? GlassTokens.softLilac.opacity(0.85)
                        : GlassTokens.softLilac.opacity(0.28),
                    lineWidth: 0.65
                )
            }
            .padding(.bottom, 2)
            .help(
                coordinator.speechInput.statusMessage
                    ?? (isListening ? "正在端侧语音听写（点击停止）" : "原生语音输入（macOS 端侧实时转字）")
            )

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
            .background(
                colorScheme == .dark
                    ? Color(red: 0.11, green: 0.08, blue: 0.18).opacity(0.65)
                    : Color.white.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 17, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(
                        GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.28 : 0.34),
                        lineWidth: 0.65
                    )
            }

            composerActionCluster
                .padding(.bottom, 2)
        }
    }

    private func inheritedHistoryPill(_ branch: BranchMetadata) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(GlassTokens.morphSpring) {
                    coordinator.isInheritedHistoryExpanded.toggle()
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
                    Image(systemName: coordinator.isInheritedHistoryExpanded ? "chevron.up" : "chevron.down")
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

            if coordinator.isInheritedHistoryExpanded {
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

    @ViewBuilder
    private var composerActionCluster: some View {
        GlassEffectContainer(spacing: 5) {
            HStack(spacing: 5) {
                if coordinator.showBranchButton {
                    let canBranch = coordinator.canTriggerBranch
                    let branchFill: Color = canBranch
                        ? GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.36 : 0.24)
                        : GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.10 : 0.06)

                    let branchBtn = Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendBranchFromComposer()
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(canBranch ? (colorScheme == .dark ? Color.white : GlassTokens.branchViolet) : GlassTokens.branchViolet.opacity(0.42))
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
                        branchBtn
                            .glassEffect(
                                canBranch ? .clear.tint(GlassTokens.branchViolet.opacity(0.45)).interactive() : .clear,
                                in: .circle
                            )
                            .glassEffectID("composer.branch", in: glassNS)
                            .glassEffectTransition(.materialize)
                    } else {
                        branchBtn
                            .overlay {
                                Circle().strokeBorder(
                                    GlassTokens.softLilac.opacity(canBranch ? (colorScheme == .dark ? 0.55 : 0.42) : 0.20),
                                    lineWidth: 0.65
                                )
                            }
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }

                if coordinator.isStreaming {
                    let stopBtn = Button {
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
                        stopBtn
                            .glassEffect(.clear.tint(GlassTokens.stopPlum.opacity(0.65)).interactive(), in: .circle)
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        stopBtn
                            .overlay {
                                Circle().strokeBorder(GlassTokens.softLilac.opacity(0.60), lineWidth: 0.65)
                            }
                    }
                } else {
                    let canSend = coordinator.canSendInCurrent
                    let activeFill: Color = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.72 : 0.88)
                    let idleFill: Color = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.16 : 0.11)

                    let sendBtn = Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendComposerQuestion()
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : GlassTokens.softLilac.opacity(0.60))
                            .frame(width: 28, height: 28)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .background(canSend ? activeFill : idleFill, in: Circle())
                    .help("发送消息（↵）")

                    if tuning.useInnerGlassButtons {
                        sendBtn
                            .glassEffect(
                                canSend ? .clear.tint(GlassTokens.primaryPurple.opacity(0.65)).interactive() : .clear,
                                in: .circle
                            )
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        sendBtn
                            .overlay {
                                Circle().strokeBorder(
                                    GlassTokens.softLilac.opacity(canSend ? 0.72 : 0.26),
                                    lineWidth: 0.65
                                )
                            }
                    }
                }
            }
        }
    }

    private var composerPlaceholder: String {
        if coordinator.isAutoScreenCaptureEnabled {
            return "自动识屏已开，直接发消息将附带当前画面…"
        }
        if coordinator.pendingImage != nil {
            return "针对屏幕截图提问，回车默认分析画面…"
        }
        if coordinator.subSelection != nil {
            return "针对选中片段追问…"
        }
        if !coordinator.messages.isEmpty {
            return "继续和 \(coordinator.assistantDisplayName) 聊…"
        }
        if coordinator.context != nil {
            return "针对这段内容提问，或点上方按钮…"
        }
        if coordinator.sessionBackend == .antigravity {
            return coordinator.externalSessionID != nil
                ? "继续当前 Antigravity 会话（--resume）…"
                : "直接和 Antigravity 真身聊（含记忆与工具）…"
        }
        return "和 \(coordinator.assistantDisplayName) 说点什么…"
    }
}
