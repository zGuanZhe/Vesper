import AppKit
import SwiftUI
import VesperCore

struct ConversationFeedView: View {
    let messages: [ConversationMessage]
    let assistantDisplayName: String
    let copiedFeedbackID: String?
    var maxHeight: CGFloat = GlassTokens.maxConversationHeight
    let onCopyMessage: (ConversationMessage) -> Void
    let onRetry: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hasMoreBelow = false
    @State private var measuredContentHeight: CGFloat = 56
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: measuredContentHeight > maxHeight) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { message in
                            messageRow(message)
                                .id(message.id)
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .move(edge: .bottom)),
                                    removal: .opacity
                                ))
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("conversation-bottom")
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .onGeometryChange(for: CGFloat.self) { geo in
                        geo.size.height
                    } action: { newHeight in
                        if newHeight > 1 {
                            measuredContentHeight = ceil(newHeight)
                        }
                    }
                }
                .frame(height: min(max(measuredContentHeight, 44), maxHeight))
                .mask {
                    if measuredContentHeight > maxHeight {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 12)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 10)
                        }
                    } else {
                        Color.black
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    let distanceFromBottom = geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height
                    return distanceFromBottom > 24
                } action: { _, below in
                    hasMoreBelow = below
                }
                .onChange(of: messages.last?.toolSteps.count ?? 0) { oldCount, newCount in
                    guard newCount > oldCount, messages.last?.isStreaming == true else { return }
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("conversation-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: messages.count) { oldCount, newCount in
                    guard newCount > oldCount else { return }
                    // Anchor the start of the latest turn at the top so streaming replies never yank
                    // the reader to the bottom before they finish reading the first page.
                    let anchorID: UUID?
                    if let last = messages.last {
                        if last.role == .assistant,
                           messages.count >= 2,
                           messages[messages.count - 2].role == .user {
                            anchorID = messages[messages.count - 2].id
                        } else {
                            anchorID = last.id
                        }
                    } else {
                        anchorID = nil
                    }
                    if let anchorID {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(anchorID, anchor: .top)
                        }
                    }
                }

                if hasMoreBelow && measuredContentHeight > maxHeight {
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("conversation-bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.9) : GlassTokens.branchViolet)
                            .frame(width: 24, height: 24)
                            .background(
                                (colorScheme == .dark
                                    ? Color(red: 0.22, green: 0.16, blue: 0.36).opacity(0.86)
                                    : Color(red: 0.94, green: 0.90, blue: 1.0).opacity(0.92)),
                                in: Circle()
                            )
                            .overlay {
                                Circle().strokeBorder(GlassTokens.softLilac.opacity(0.45), lineWidth: 0.6)
                            }
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
                    .help("滚动到底部")
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: ConversationMessage) -> some View {
        switch message.role {
        case .user:
            userBubble(message)
        case .assistant:
            assistantBlock(message)
        case .system:
            EmptyView()
        }
    }

    private func userBubble(_ message: ConversationMessage) -> some View {
        let attachedImages = message.parts.compactMap { part -> Data? in
            if case .image(let data, _) = part { return data }
            return nil
        }

        return HStack {
            Spacer(minLength: 36)
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(Array(attachedImages.enumerated()), id: \.offset) { _, imageData in
                    if let nsImage = NSImage(data: imageData) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 168, maxHeight: 108)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(GlassTokens.softLilac.opacity(0.35), lineWidth: 0.65)
                            }
                    }
                }

                if let quote = message.attachedQuote, !quote.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac)
                        Text(quote.replacingOccurrences(of: "\n", with: " "))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.14 : 0.09), in: Capsule())
                    .frame(maxWidth: 260, alignment: .trailing)
                }

                HStack(spacing: 5) {
                    if let tag = message.actionTag {
                        Image(systemName: tag == "translate" ? "character.bubble" : "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac)
                    }
                    Text(message.displayText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7.5)
                .background(
                    GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.28 : 0.16),
                    in: UnevenRoundedRectangle(
                        topLeadingRadius: 15,
                        bottomLeadingRadius: 15,
                        bottomTrailingRadius: 5,
                        topTrailingRadius: 15,
                        style: .continuous
                    )
                )
                .overlay {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 15,
                        bottomLeadingRadius: 15,
                        bottomTrailingRadius: 5,
                        topTrailingRadius: 15,
                        style: .continuous
                    )
                    .strokeBorder(GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.36 : 0.32), lineWidth: 0.65)
                }
            }
        }
    }

    private func assistantBlock(_ message: ConversationMessage) -> some View {
        let isLatestAssistant = messages.last(where: { $0.role == .assistant })?.id == message.id
        return AssistantMessageView(
            message: message,
            assistantDisplayName: assistantDisplayName,
            isCopied: copiedFeedbackID == message.id.uuidString,
            canRegenerate: isLatestAssistant && !message.isStreaming,
            onCopy: { onCopyMessage(message) },
            onRetry: onRetry
        )
    }
}

private struct AssistantMessageView: View {
    let message: ConversationMessage
    let assistantDisplayName: String
    let isCopied: Bool
    let canRegenerate: Bool
    let onCopy: () -> Void
    let onRetry: () -> Void

    @State private var showReasoning = false
    @State private var showAllToolSteps = false
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(GlassTokens.primaryPurple.opacity(0.85))
                        .frame(width: 5.5, height: 5.5)
                    Text(assistantDisplayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(GlassTokens.softLilac)
                }

                if message.hasToolSteps {
                    toolStepsConversationFeed
                }

                if message.hasReasoning && !message.hasToolSteps {
                    reasoningDisclosure
                }

                if !message.displayText.isEmpty {
                    MarkdownMathView(markdown: message.displayText)
                } else if message.isStreaming && !message.hasReasoning && !message.hasToolSteps {
                    HStack(spacing: 8) {
                        BreathingDotsView()
                        Text("思考中")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }

                if let errorMessage = message.errorMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(GlassTokens.orchidGlow)
                            .padding(.top, 1)
                        Text(errorMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("重试", action: onRetry)
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(GlassTokens.softLilac)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(GlassTokens.stopPlum.opacity(colorScheme == .dark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !message.isStreaming && !message.displayText.isEmpty {
                    HStack(spacing: 12) {
                        Button(action: onCopy) {
                            HStack(spacing: 3.5) {
                                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(isCopied ? "已复制" : "复制")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(isCopied ? GlassTokens.softLilac : .secondary)
                        }
                        .buttonStyle(.plain)

                        if canRegenerate {
                            Button(action: onRetry) {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("重新生成")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        if let usage = message.usage {
                            Text("\(usage.totalTokens) tok")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }
                    .opacity(isHovering || isCopied ? 1.0 : 0.48)
                    .animation(.easeOut(duration: 0.16), value: isHovering)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                colorScheme == .dark
                    ? Color(red: 0.14, green: 0.11, blue: 0.22).opacity(0.46)
                    : Color(red: 0.94, green: 0.90, blue: 1.0).opacity(0.62),
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 5,
                    bottomLeadingRadius: 15,
                    bottomTrailingRadius: 15,
                    topTrailingRadius: 15,
                    style: .continuous
                )
            )
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 5,
                    bottomLeadingRadius: 15,
                    bottomTrailingRadius: 15,
                    topTrailingRadius: 15,
                    style: .continuous
                )
                .strokeBorder(
                    GlassTokens.softLilac.opacity(colorScheme == .dark ? 0.20 : 0.28),
                    lineWidth: 0.55
                )
            }
            Spacer(minLength: 14)
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var toolStepsConversationFeed: some View {
        let total = message.toolSteps.count
        let visibleSteps: [ToolActivityEvent] = (showAllToolSteps || total <= 3)
            ? message.toolSteps
            : Array(message.toolSteps.suffix(3))
        let hiddenCount = max(0, total - visibleSteps.count)

        return VStack(alignment: .leading, spacing: 4) {
            if total > 3 {
                Button {
                    withAnimation(GlassTokens.chipSpring) {
                        showAllToolSteps.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showAllToolSteps ? "chevron.up" : "list.bullet")
                            .font(.system(size: 9, weight: .semibold))
                        Text(showAllToolSteps ? "收起历史步骤（共 \(total) 步）" : "已折叠前 \(hiddenCount) 步 · 共 \(total) 步")
                            .font(.system(size: 10, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(GlassTokens.softLilac.opacity(0.90))
                    .padding(.bottom, 1)
                }
                .buttonStyle(.plain)
            }

            ForEach(visibleSteps) { step in
                HStack(alignment: .center, spacing: 6) {
                    switch step.state {
                    case .running:
                        ProgressView()
                            .controlSize(.mini)
                            .tint(GlassTokens.softLilac)
                            .scaleEffect(0.72)
                            .frame(width: 12, height: 12)
                    case .done:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.softLilac.opacity(0.88))
                            .frame(width: 12, height: 12)
                    case .error:
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(GlassTokens.orchidGlow)
                            .frame(width: 12, height: 12)
                    }

                    Text(step.title)
                        .font(.system(size: 11.5, weight: step.state == .running ? .medium : .regular))
                        .foregroundStyle(step.state == .running ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)

                    if let dur = step.durationSeconds, dur >= 0.4, step.state != .running {
                        Text(String(format: "%.1fs", dur))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.13 : 0.08),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(GlassTokens.softLilac.opacity(0.24), lineWidth: 0.55)
        }
    }

    private var reasoningDisclosure: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(GlassTokens.chipSpring) {
                    showReasoning.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: message.isStreaming && message.displayText.isEmpty ? "brain" : "sparkles.rectangle.stack")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(GlassTokens.softLilac)
                    Text(message.isStreaming && message.displayText.isEmpty ? "正在思考…" : "思考过程")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.16 : 0.10), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.28), lineWidth: 0.55)
                }
            }
            .buttonStyle(.plain)

            if showReasoning {
                Text(message.reasoning.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(GlassTokens.softLilac.opacity(0.24), lineWidth: 0.55)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }
}
