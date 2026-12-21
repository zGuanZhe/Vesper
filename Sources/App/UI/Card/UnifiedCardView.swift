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

            VStack(alignment: .leading, spacing: 10) {
                if let branch = coordinator.branchMetadata, branch.inheritedTurnCount > 0 {
                    inheritedHistoryPill(branch)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if coordinator.isRecognizingOCR {
                    ocrLoadingState
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if let context = coordinator.context {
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
                    } else {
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

                if let subSelection = coordinator.subSelection {
                    SubSelectionBarView(
                        subSelection: subSelection,
                        namespace: glassNS,
                        onTranslate: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.triggerAction(BuiltinActions.translate)
                            }
                        },
                        onExplain: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.triggerAction(BuiltinActions.explain)
                            }
                        },
                        onBranchExplain: {
                            withAnimation(GlassTokens.morphSpring) {
                                coordinator.branchExplainSubSelection()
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
            .animation(GlassTokens.morphSpring, value: coordinator.isContextExpanded)
        }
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
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(branch.badgeTitle)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(
                            colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                            in: Capsule()
                        )

                        if let label = branch.anchorLabel, !label.isEmpty {
                            Text(label.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            Text(coordinator.activeModelDisplay)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tuning.prominentSolidFill ? Color.accentColor : .primary.opacity(0.9))
                        Text("Glint")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(coordinator.activeModelDisplay)
                            .font(.system(size: 10.5, weight: .medium))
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
        HStack(spacing: 7) {
            Image(systemName: "hand.point.up.left")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            Text("直接输入提问，或去其他应用划词自动附着 · ⌥S 截图识字")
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

    private var actionPillBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(coordinator.availableActions, id: \.id) { action in
                    GlassActionCapsuleButton(
                        title: action.title,
                        systemImage: action.systemImage,
                        isProminent: action.id == BuiltinActions.translate.id,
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

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 7) {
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
                        ? (colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.10))
                        : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))

                    let branchBtn = Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendBranchFromComposer()
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(canBranch ? Color.primary : Color.primary.opacity(0.35))
                            .frame(width: 30, height: 30)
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
                            .glassEffect(canBranch ? .clear.interactive() : .clear, in: .circle)
                            .glassEffectID("composer.branch", in: glassNS)
                            .glassEffectTransition(.materialize)
                    } else {
                        branchBtn
                            .overlay {
                                if tuning.controlBorderAlpha > 0.001 {
                                    Circle().strokeBorder(
                                        Color.primary.opacity(canBranch ? tuning.controlBorderAlpha + 0.04 : tuning.controlBorderAlpha * 0.55),
                                        lineWidth: 0.6
                                    )
                                }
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
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .background(Color.red.opacity(0.78), in: Circle())
                    .help("停止生成（Esc）")

                    if tuning.useInnerGlassButtons {
                        stopBtn
                            .glassEffect(.clear.tint(Color.red.opacity(0.65)).interactive(), in: .circle)
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        stopBtn
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(tuning.controlBorderAlpha), lineWidth: 0.6)
                            }
                    }
                } else {
                    let canSend = coordinator.canSendInCurrent
                    let activeFill: Color = tuning.prominentSolidFill
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.56 : 0.84)
                        : (colorScheme == .dark ? Color.white.opacity(0.26) : Color.black.opacity(0.80))
                    let idleFill: Color = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)

                    let sendBtn = Button {
                        withAnimation(GlassTokens.morphSpring) {
                            coordinator.sendComposerQuestion()
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(canSend ? .white : .primary.opacity(0.42))
                            .frame(width: 30, height: 30)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .background(canSend ? activeFill : idleFill, in: Circle())
                    .help("在当前对话继续发送（↵）")

                    if tuning.useInnerGlassButtons {
                        sendBtn
                            .glassEffect(canSend ? .clear.interactive() : .clear, in: .circle)
                            .glassEffectID("composer.action", in: glassNS)
                    } else {
                        sendBtn
                            .overlay {
                                if tuning.controlBorderAlpha > 0.001 {
                                    Circle().strokeBorder(
                                        Color.primary.opacity(canSend ? tuning.controlBorderAlpha + 0.1 : tuning.controlBorderAlpha * 0.7),
                                        lineWidth: 0.6
                                    )
                                }
                            }
                    }
                }
            }
        }
    }

    private var composerPlaceholder: String {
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
