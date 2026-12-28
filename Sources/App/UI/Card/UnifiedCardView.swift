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
    @State private var liquidCurtain: CGFloat = 1.35
    @Environment(\.colorScheme) private var colorScheme
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            VStack(alignment: .leading, spacing: 8) {
                if coordinator.hasLivePreviewCard {
                    computerUseLiveViewportCard
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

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
                        maxHeight: effectiveConversationMaxHeight,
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

                if coordinator.isAwaitingManualTakeover && !coordinator.isStreaming {
                    manualTakeoverBar
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                composerBar
                    .opacity(coordinator.isContentRevealed ? 1.0 : 0.0)
                    .offset(x: coordinator.isContentRevealed ? 0 : -12)
                    .blur(radius: coordinator.isContentRevealed ? 0 : 4.0)
                    .animation(
                        coordinator.isContentRevealed
                            ? .timingCurve(0.22, 0.0, 0.16, 1.0, duration: 0.34).delay(0.02)
                            : .easeIn(duration: 0.14),
                        value: coordinator.isContentRevealed
                    )
            }
            .padding(.horizontal, GlassTokens.cardPadding)
            .padding(.bottom, GlassTokens.cardPadding)
            .animation(GlassTokens.morphSpring, value: coordinator.phase)
            .animation(GlassTokens.morphSpring, value: coordinator.hasLivePreviewCard)
            .animation(GlassTokens.morphSpring, value: coordinator.showLivePreviewExpanded)
            .animation(GlassTokens.chipSpring, value: coordinator.isAwaitingManualTakeover)
            .animation(GlassTokens.morphSpring, value: coordinator.context?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.subSelection?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.pendingImage?.id)
            .animation(GlassTokens.chipSpring, value: coordinator.isAutoScreenCaptureEnabled)
            .animation(GlassTokens.morphSpring, value: coordinator.isContextExpanded)
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(LiquidCurtainMaskModifier(progress: liquidCurtain))
        .onAppear {
            liquidCurtain = coordinator.isContentRevealed ? 1.35 : 0.0
        }
        .onChange(of: coordinator.isContentRevealed) { _, revealed in
            if revealed {
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    liquidCurtain = 1.35
                } else {
                    liquidCurtain = 0.0
                    withAnimation(.timingCurve(0.22, 0.0, 0.16, 1.0, duration: 0.35)) {
                        liquidCurtain = 1.35
                    }
                }
            } else {
                withAnimation(.timingCurve(0.36, 0.0, 0.24, 1.0, duration: 0.15)) {
                    liquidCurtain = 0.0
                }
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .preference(key: CardPreferredHeightKey.self, value: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            let hasExpandedReadingSurface = !coordinator.messages.isEmpty
                || (coordinator.context != nil && coordinator.isContextExpanded)
            let effectiveScrim = min(
                0.38,
                max(0.0, tuning.scrimAlpha + (hasExpandedReadingSurface ? 0.12 : 0.0))
            )
            Rectangle()
                .fill(
                    colorScheme == .dark
                        ? Color(red: 0.09, green: 0.06, blue: 0.17).opacity(effectiveScrim)
                        : Color(red: 0.97, green: 0.94, blue: 1.0).opacity(effectiveScrim)
                )
                .animation(.easeOut(duration: 0.22), value: hasExpandedReadingSurface)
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
                if let branch = coordinator.branchMetadata {
                    HStack(spacing: 5) {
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
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .allowsHitTesting(false)
                } else {
                    backendQuickToggle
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
            .opacity(coordinator.isContentRevealed ? (coordinator.isWindowFocused ? 1.0 : 0.78) : 0.0)
            .offset(x: coordinator.isContentRevealed ? 0 : -8)
            .blur(radius: coordinator.isContentRevealed ? 0 : 3)
            .animation(.easeOut(duration: 0.26), value: coordinator.isContentRevealed)
            .animation(.easeOut(duration: 0.20), value: coordinator.isWindowFocused)
        }
        .frame(height: GlassTokens.headerHeight)
    }

    private var backendQuickToggle: some View {
        HStack(spacing: 2) {
            backendSegmentButton(
                kind: .openAICompatible,
                title: "极速",
                symbol: "bolt.fill",
                helpText: "极速网关模式（毫秒响应，默认不留聊天记录）"
            )
            backendSegmentButton(
                kind: .antigravity,
                title: "AGY",
                symbol: "sparkles",
                helpText: "Antigravity 操控模式（默认预载 codex-plus-cu · 边操作桌面边聊）"
            )
        }
        .padding(2)
        .background(
            Color(red: 0.08, green: 0.06, blue: 0.16)
                .opacity(colorScheme == .dark ? 0.34 : 0.10),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(
                GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.24 : 0.28),
                lineWidth: 0.55
            )
        }
        .fixedSize(horizontal: true, vertical: false)
        .opacity(coordinator.isStreaming ? 0.6 : 1.0)
    }

    private func backendSegmentButton(
        kind: ChatBackendKind,
        title: String,
        symbol: String,
        helpText: String
    ) -> some View {
        let isSelected = coordinator.sessionBackend == kind
        return Button {
            withAnimation(.spring(duration: 0.22, bounce: 0.15)) {
                coordinator.switchBackend(kind)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(
                isSelected
                    ? Color.white
                    : Color.primary.opacity(colorScheme == .dark ? 0.62 : 0.58)
            )
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background {
                if isSelected {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: kind == .antigravity
                                    ? [GlassTokens.primaryPurple.opacity(0.92), GlassTokens.orchidGlow.opacity(0.84)]
                                    : [GlassTokens.primaryPurple.opacity(0.76), GlassTokens.branchViolet.opacity(0.78)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .matchedGeometryEffect(id: "backendActivePill", in: glassNS)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(coordinator.isStreaming)
        .help(helpText)
    }

    private var modelQuickSwitcher: some View {
        Menu {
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
            HStack(spacing: 3.5) {
                Text(coordinator.activeModelDisplay)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTokens.softLilac.opacity(0.85))
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(
                GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.12 : 0.09),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    GlassTokens.softLilac.opacity(0.22),
                    lineWidth: 0.55
                )
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: 100, alignment: .leading)
        .help("切换当前引擎使用的模型")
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

    // MARK: - Composer Bar (Row 1: Full-Width Input + Send | Row 2: Capability Strip)

    private var composerBar: some View {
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
                            coordinator.onRequestFocusComposer?()
                        }
                        .animation(.easeOut(duration: 0.20), value: coordinator.isWindowFocused)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: coordinator.isWindowFocused
                                    ? (colorScheme == .dark
                                        ? [
                                            Color.white.opacity(0.26),
                                            GlassTokens.softLilac.opacity(0.32),
                                            GlassTokens.softLilac.opacity(0.16)
                                        ]
                                        : [
                                            Color.white.opacity(0.84),
                                            GlassTokens.softLilac.opacity(0.36)
                                        ])
                                    : (colorScheme == .dark
                                        ? [
                                            Color.white.opacity(0.14),
                                            GlassTokens.softLilac.opacity(0.12)
                                        ]
                                        : [
                                            Color.white.opacity(0.56),
                                            GlassTokens.softLilac.opacity(0.18)
                                        ]),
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

    private var composerCapabilityRow: some View {
        let screenActive = coordinator.isAutoScreenCaptureEnabled || coordinator.pendingImage != nil
        let isListening = coordinator.speechInput.isListening

        return HStack(spacing: 6) {
            composerToolButton(
                systemImage: screenActive ? "camera.viewfinder" : "viewfinder",
                isActive: screenActive,
                isLoading: coordinator.isCapturingFullScreen,
                isDisabled: coordinator.isCapturingFullScreen,
                helpText: screenActive
                    ? "自动识屏已开启（点击关闭 · ⌘I）"
                    : "开启自动识屏：发送消息默认附加当前屏幕截图（⌘I）"
            ) {
                withAnimation(GlassTokens.chipSpring) {
                    coordinator.toggleAutoScreenCapture()
                }
            }

            composerToolButton(
                systemImage: "play.rectangle",
                isActive: false,
                isLoading: coordinator.isFetchingVideo,
                isDisabled: coordinator.isStreaming || coordinator.isFetchingVideo || coordinator.isCapturingFullScreen,
                helpText: "看视频并总结（支持 MoonDigest 复制 Markdown、写入 Obsidian 或 MCP 直连）"
            ) {
                withAnimation(GlassTokens.morphSpring) {
                    coordinator.summarizeCurrentVideo()
                }
            }

            composerToolButton(
                systemImage: isListening ? "waveform" : "mic",
                isActive: isListening,
                isLoading: false,
                isDisabled: false,
                helpText: coordinator.speechInput.statusMessage
                    ?? (isListening ? "正在端侧语音听写（点击停止）" : "原生语音输入（macOS 端侧实时转字）")
            ) {
                coordinator.toggleVoiceDictation()
            }

            if !coordinator.isBranchWindow {
                composerToolButton(
                    systemImage: "scribble.variable",
                    isActive: false,
                    isLoading: false,
                    isDisabled: false,
                    helpText: "屏上画板：在当前屏幕上随手圈画（⌥W）"
                ) {
                    coordinator.onRequestToggleScreenCanvas?()
                }

                composerToolButton(
                    systemImage: "pin",
                    isActive: false,
                    isLoading: false,
                    isDisabled: false,
                    helpText: "直接框选桌面区域切成悬浮贴图（⌥P · 恢复上次 ⌥⇧P）"
                ) {
                    coordinator.onRequestSnipToPin?()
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
        .overlay {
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
        .opacity(isDisabled ? 0.52 : 1.0)
        .help(helpText)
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
                    let activeFill: Color = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.74 : 0.88)
                    let idleFill: Color = GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.11 : 0.08)

                    let sendBtn = Button {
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
                                    LinearGradient(
                                        colors: canSend
                                            ? [Color.white.opacity(0.55), GlassTokens.softLilac.opacity(0.68)]
                                            : (colorScheme == .dark
                                                ? [Color.white.opacity(0.24), GlassTokens.softLilac.opacity(0.16)]
                                                : [Color.white.opacity(0.70), GlassTokens.softLilac.opacity(0.24)]),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.6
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
                ? "接着让 Hiyori 帮你操作，或直接追问…"
                : "让 Hiyori 帮你操作桌面或浏览器…"
        }
        return "和 \(coordinator.assistantDisplayName) 说点什么（/do 直接操控）…"
    }

    private var effectiveConversationMaxHeight: CGFloat {
        // Guarantee header + live PiP viewport + conversation + takeover bar + composer always stay
        // strictly within `GlassTokens.maxPanelHeight` (500pt) so the pinned PiP preview is never pushed off-screen.
        var budget = GlassTokens.maxConversationHeight
        if coordinator.hasLivePreviewCard {
            let showingExpandedFrame = coordinator.showLivePreviewExpanded && coordinator.livePreview.latestFrame != nil
            budget = showingExpandedFrame ? 152 : 298
        }
        if coordinator.isAwaitingManualTakeover && !coordinator.isStreaming {
            budget -= 44
        }
        let extraComposer = max(0, composerHeight - IMEComposerTextView.minHeight)
        return max(88, budget - extraComposer)
    }

    // MARK: - Embedded Computer Use Live PiP Viewport & Takeover Pill

    private var computerUseLiveViewportCard: some View {
        let isLive = coordinator.isComputerUseExecuting || coordinator.livePreview.isActiveSession
        let currentTitle = coordinator.activeToolActivity?.title
            ?? (isLive ? "正在同步操控画面…" : "最近一帧操控画面")
        let appBadge = coordinator.livePreview.targetAppName ?? "桌面操控"
        let stepCount = coordinator.messages.last(where: { $0.role == .assistant })?.toolSteps.count ?? 0
        let frame = coordinator.livePreview.latestFrame

        return VStack(spacing: 0) {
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

    private var manualTakeoverBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.wave.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTokens.softLilac)
            Text("这边需要你先操作或确认一下喔")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                withAnimation(GlassTokens.morphSpring) {
                    coordinator.continueAfterManualTakeover()
                }
            } label: {
                Text("弄好啦，继续")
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

/// True frame-interpolated `Animatable` horizontal soft-edge reveal mask so inner UI washes in
/// seamlessly along with `GlassCardPanel`'s liquid glass wave (`progress: 0.0 -> 1.35`).
private struct LiquidCurtainMaskModifier: ViewModifier, @MainActor Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask {
            if progress >= 1.34 {
                Color.black
            } else if progress <= 0.001 {
                Color.clear
            } else {
                let feather: CGFloat = 0.34
                let lead = min(1.0, max(0.0, progress - feather))
                let trail = min(1.0, max(lead + 0.001, progress))
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: lead),
                        .init(color: .clear, location: trail)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
    }
}
