import AppKit
import ApplicationServices
import SwiftUI
import GlintCore

struct UnifiedCardView: View {
    @Bindable var coordinator: CardSessionCoordinator
    let onPreferredHeightChange: (CGFloat) -> Void
    let onLayoutModeChange: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @Namespace private var glassNS
    @State private var composerHeight: CGFloat = IMEComposerTextView.minHeight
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
                    } else if coordinator.pendingImage == nil {
                        readyHintBar
                            .transition(.opacity)
                    }
                }

                if !coordinator.messages.isEmpty {
                    ConversationFeedView(
                        messages: coordinator.messages,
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
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
            .animation(GlassTokens.morphSpring, value: coordinator.isContextExpanded)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .top)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: CGFloat(tuning.cornerRadius), style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(red: 0.05, green: 0.06, blue: 0.09).opacity(tuning.scrimAlpha)
                            : Color.white.opacity(tuning.scrimAlpha)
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
    }

    // MARK: - Subviews

    private var headerBar: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if let branch = coordinator.branchMetadata {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GlassTokens.branchViolet)
                            Text(branch.badgeTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(
                            GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.22 : 0.14),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(GlassTokens.branchViolet.opacity(0.38), lineWidth: 0.55)
                        }

                        if let label = branch.anchorLabel, !label.isEmpty {
                            Text(label.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            Text(coordinator.activeModelDisplay)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.primaryBlue)
                        Text("Glint")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(coordinator.activeModelDisplay)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .allowsHitTesting(false)

                Spacer(minLength: 8)

                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        if coordinator.hasPreviousSessionToRestore {
                            GlassHeaderIconButton(
                                systemImage: "arrow.uturn.backward",
                                helpText: "恢复上次对话（⌘Z）"
                            ) {
                                withAnimation(GlassTokens.morphSpring) {
                                    coordinator.restoreLatestSession()
                                }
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
                            isActive: coordinator.isPinned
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

    private var ocrLoadingState: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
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
            if tuning.controlBorderAlpha > 0.001 {
                RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.65), lineWidth: 0.55)
            }
        }
    }

    private var readyHintBar: some View {
        let trusted = AXIsProcessTrusted()
        return Group {
            if !trusted {
                Button {
                    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                    AXIsProcessTrustedWithOptions(options)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(GlassTokens.pinAmber)
                        Text("未获辅助功能权限，无法自动捕获外部划词 · 点此去授权")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(GlassTokens.pinAmber.opacity(colorScheme == .dark ? 0.16 : 0.12), in: RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                            .strokeBorder(GlassTokens.pinAmber.opacity(0.42), lineWidth: 0.65)
                    }
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "hand.point.up.left")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                    Text("直接提问，或去其他应用划词自动附着 · ⌥S 截图识字")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: GlassTokens.chipCornerRadius, style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10),
                            style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])
                        )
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
        case BuiltinActions.translate.id: return .primaryBlue
        case BuiltinActions.explain.id: return .explainViolet
        case BuiltinActions.copy.id: return .copyMint
        default: return .neutral
        }
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Button {
                coordinator.onRequestCaptureFullScreen?()
            } label: {
                Group {
                    if coordinator.isCapturingFullScreen {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                coordinator.pendingImage != nil
                                    ? GlassTokens.copyMint
                                    : Color.primary.opacity(0.72)
                            )
                    }
                }
                .frame(width: 28, height: 28)
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isCapturingFullScreen)
            .background(
                coordinator.pendingImage != nil
                    ? GlassTokens.copyMint.opacity(colorScheme == .dark ? 0.22 : 0.14)
                    : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)),
                in: Circle()
            )
            .overlay {
                Circle().strokeBorder(
                    coordinator.pendingImage != nil
                        ? GlassTokens.copyMint.opacity(0.45)
                        : Color.primary.opacity(tuning.controlBorderAlpha * 0.7),
                    lineWidth: 0.6
                )
            }
            .padding(.bottom, 2)
            .help("附加当前整个屏幕截图（⌘I）")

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
                colorScheme == .dark ? Color.black.opacity(tuning.wellAlpha) : Color.white.opacity(tuning.wellAlpha),
                in: RoundedRectangle(cornerRadius: 17, style: .continuous)
            )
            .overlay {
                if tuning.controlBorderAlpha > 0.001 {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(tuning.controlBorderAlpha * 0.85)
                                : Color.black.opacity(tuning.controlBorderAlpha * 0.6),
                            lineWidth: 0.6
                        )
                }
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
                        .foregroundStyle(.secondary)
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
                    colorScheme == .dark ? Color.black.opacity(tuning.wellAlpha * 0.85) : Color.white.opacity(tuning.wellAlpha),
                    in: Capsule()
                )
                .overlay {
                    if tuning.controlBorderAlpha > 0.001 {
                        Capsule().strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.65), lineWidth: 0.55)
                    }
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
                                    .foregroundStyle(.tertiary)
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
                    colorScheme == .dark ? Color.black.opacity(tuning.wellAlpha) : Color.white.opacity(tuning.wellAlpha),
                    in: RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                )
                .overlay {
                    if tuning.controlBorderAlpha > 0.001 {
                        RoundedRectangle(cornerRadius: GlassTokens.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.55), lineWidth: 0.55)
                    }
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
                        ? GlassTokens.branchViolet.opacity(colorScheme == .dark ? 0.34 : 0.22)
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
                                    GlassTokens.branchViolet.opacity(canBranch ? (colorScheme == .dark ? 0.62 : 0.45) : 0.22),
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
                    .background(Color.red.opacity(0.80), in: Circle())
                    .help("停止生成（Esc）")

                    if tuning.useInnerGlassButtons {
                        stopBtn
                            .glassEffect(.clear.tint(Color.red.opacity(0.65)).interactive(), in: .circle)
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        stopBtn
                            .overlay {
                                Circle().strokeBorder(Color.red.opacity(0.65), lineWidth: 0.65)
                            }
                    }
                } else {
                    let canSend = coordinator.canSendInCurrent
                    let activeFill: Color = GlassTokens.primaryBlue.opacity(colorScheme == .dark ? 0.62 : 0.88)
                    let idleFill: Color = GlassTokens.primaryBlue.opacity(colorScheme == .dark ? 0.14 : 0.10)

                    let sendBtn = Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendComposerQuestion()
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : GlassTokens.primaryBlue.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .background(canSend ? activeFill : idleFill, in: Circle())
                    .help("在当前对话继续发送（↵）")

                    if tuning.useInnerGlassButtons {
                        sendBtn
                            .glassEffect(
                                canSend ? .clear.tint(GlassTokens.primaryBlue.opacity(0.65)).interactive() : .clear,
                                in: .circle
                            )
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        sendBtn
                            .overlay {
                                Circle().strokeBorder(
                                    GlassTokens.primaryBlue.opacity(canSend ? 0.72 : 0.26),
                                    lineWidth: 0.65
                                )
                            }
                    }
                }
            }
        }
    }

    private var composerPlaceholder: String {
        if coordinator.pendingImage != nil {
            return "针对屏幕截图提问，回车默认分析画面…"
        }
        if coordinator.subSelection != nil {
            return "针对选中片段追问…"
        }
        if !coordinator.messages.isEmpty {
            return "继续追问…"
        }
        if coordinator.context != nil {
            return "针对这段内容提问，或点上方按钮…"
        }
        return "问任何问题…"
    }
}
