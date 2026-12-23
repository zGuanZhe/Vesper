import SwiftUI
import VesperCore

/// Dedicated, searchable session manager popover supporting resume (including Antigravity `--resume`),
/// pinning, backend filtering, Markdown export, and cleanup.
struct SessionHistoryPopoverView: View {
    let sessions: [ConversationSession]
    let activeSessionID: UUID
    let copiedFeedbackID: String?
    let onSelect: (ConversationSession) -> Void
    let onTogglePin: (ConversationSession) -> Void
    let onExportMarkdown: (ConversationSession) -> Void
    let onArchiveObsidian: (ConversationSession) -> Void
    let onDelete: (UUID) -> Void
    let onClearUnpinned: () -> Void

    @State private var query: String = ""
    @State private var backendFilter: ChatBackendKind? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var filteredSessions: [ConversationSession] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sessions.filter { session in
            if let backendFilter, session.backend != backendFilter {
                return false
            }
            if q.isEmpty { return true }
            if session.displayTitle.lowercased().contains(q) { return true }
            return session.messages.contains { $0.displayText.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("会话管理", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(GlassTokens.primaryPurple)
                Spacer()
                Text("\(filteredSessions.count) / \(sessions.count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                TextField("搜索标题或聊天内容…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 5) {
                filterChip(title: "全部", target: nil)
                filterChip(title: "Antigravity", target: .antigravity)
                filterChip(title: "极速网关", target: .openAICompatible)
                Spacer()
            }

            Divider()

            if filteredSessions.isEmpty {
                VStack(spacing: 4) {
                    Text(sessions.isEmpty ? "还没有历史对话" : "没有匹配的对话")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredSessions) { session in
                            SessionRowView(
                                session: session,
                                isActive: session.id == activeSessionID,
                                isExported: copiedFeedbackID == "history.export.\(session.id.uuidString)",
                                isArchived: copiedFeedbackID == "history.archive.\(session.id.uuidString)",
                                onSelect: { onSelect(session) },
                                onTogglePin: { onTogglePin(session) },
                                onExportMarkdown: { onExportMarkdown(session) },
                                onArchiveObsidian: { onArchiveObsidian(session) },
                                onDelete: { onDelete(session.id) }
                            )
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            if sessions.contains(where: { !$0.isPinned }) {
                Divider()
                HStack {
                    Spacer()
                    Button {
                        onClearUnpinned()
                    } label: {
                        Label("清空未置顶会话", systemImage: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(GlassTokens.dangerRed)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(GlassTokens.dangerRed.opacity(colorScheme == .dark ? 0.16 : 0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(11)
        .frame(width: 312)
    }

    private func filterChip(title: String, target: ChatBackendKind?) -> some View {
        let selected = backendFilter == target
        return Button {
            backendFilter = target
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    selected
                        ? GlassTokens.primaryPurple.opacity(0.82)
                        : GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.12 : 0.08),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

private struct SessionRowView: View {
    let session: ConversationSession
    let isActive: Bool
    let isExported: Bool
    let isArchived: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onExportMarkdown: () -> Void
    let onArchiveObsidian: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if session.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(GlassTokens.orchidGlow)
                        }
                        Text(session.displayTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    HStack(spacing: 5) {
                        Text(session.backend.shortBadge)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(session.backend == .antigravity ? .white : GlassTokens.primaryPurple)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                session.backend == .antigravity
                                    ? GlassTokens.primaryPurple.opacity(0.75)
                                    : GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.20 : 0.12),
                                in: Capsule()
                            )

                        if session.externalSessionID != nil {
                            Text("可续聊")
                                .font(.system(size: 9))
                                .foregroundStyle(GlassTokens.softLilac)
                        }

                        Text("\(session.messages.count) 条 · \(session.updatedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            if isHovering || isExported || isArchived {
                HStack(spacing: 2) {
                    Button(action: onTogglePin) {
                        Image(systemName: session.isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 9.5))
                            .foregroundStyle(session.isPinned ? GlassTokens.orchidGlow : .secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help(session.isPinned ? "取消置顶" : "置顶会话")

                    Button(action: onArchiveObsidian) {
                        Image(systemName: isArchived ? "checkmark" : "archivebox")
                            .font(.system(size: 9.5))
                            .foregroundStyle(isArchived ? GlassTokens.orchidGlow : .secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("归档到 Obsidian")

                    Button(action: onExportMarkdown) {
                        Image(systemName: isExported ? "checkmark" : "square.and.arrow.up")
                            .font(.system(size: 9.5))
                            .foregroundStyle(isExported ? GlassTokens.softLilac : .secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("复制整段对话为 Markdown")

                    Button(action: onDelete) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(GlassTokens.dangerRed)
                            .frame(width: 20, height: 20)
                            .background(GlassTokens.dangerRed.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("删除会话")
                }
                .padding(.trailing, 4)
            }
        }
        .background(
            isActive
                ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.24 : 0.15)
                : (isHovering ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.12 : 0.07) : Color.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
