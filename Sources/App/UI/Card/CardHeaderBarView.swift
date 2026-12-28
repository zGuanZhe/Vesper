import SwiftUI
import VesperCore

struct CardHeaderBarView: View {
    @Bindable var coordinator: CardSessionCoordinator
    let glassNS: Namespace.ID
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @State private var showHistoryPopover = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                if let branch = coordinator.branchMetadata {
                    branchHeaderBadge(branch)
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
                                helpText: ttsOn ? "语音播报已开启（点击静音）" : "语音播报已静音（点击开启）",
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

    private func branchHeaderBadge(_ branch: BranchMetadata) -> some View {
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
    }

    private var backendQuickToggle: some View {
        HStack(spacing: 2) {
            backendSegmentButton(
                kind: .openAICompatible,
                title: "极速",
                symbol: "bolt.fill",
                helpText: "极速对话模式（默认不保留历史）"
            )
            backendSegmentButton(
                kind: .antigravity,
                title: "AGY",
                symbol: "sparkles",
                helpText: "AGY 操控模式（支持桌面与浏览器操作）"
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
            Section(coordinator.sessionBackend == .antigravity ? "AGY 模型" : "网关模型") {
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
                Text(coordinator.activeModelDisplay)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(GlassTokens.softLilac.opacity(0.85))
            }
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(
                GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.09),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.26 : 0.24),
                    lineWidth: 0.55
                )
            }
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: 112, alignment: .leading)
        .help("切换模型")
    }
}
