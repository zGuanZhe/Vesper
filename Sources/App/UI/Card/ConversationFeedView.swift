import AppKit
import SwiftUI
import GlintCore
import Textual

struct ConversationFeedView: View {
    let messages: [ConversationMessage]
    let copiedFeedbackID: String?
    let onCopyMessage: (ConversationMessage) -> Void
    let onRetry: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var userScrolledUp = false
    @State private var measuredContentHeight: CGFloat = 56
    private var tuning = GlassTuningConfig.shared

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: measuredContentHeight > GlassTokens.maxConversationHeight) {
                VStack(alignment: .leading, spacing: 12) {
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
            .frame(height: min(max(measuredContentHeight, 44), GlassTokens.maxConversationHeight))
            .mask {
                if measuredContentHeight > GlassTokens.maxConversationHeight {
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
                return distanceFromBottom > 48
            } action: { _, isAwayFromBottom in
                userScrolledUp = isAwayFromBottom
            }
            .onChange(of: messages.last?.displayText) { _, _ in
                guard !userScrolledUp else { return }
                proxy.scrollTo("conversation-bottom", anchor: .bottom)
            }
            .onChange(of: messages.count) { _, _ in
                userScrolledUp = false
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("conversation-bottom", anchor: .bottom)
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
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.6)
                            }
                    }
                }

                if let quote = message.attachedQuote, !quote.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(quote.replacingOccurrences(of: "\n", with: " "))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                    .frame(maxWidth: 260, alignment: .trailing)
                }

                HStack(spacing: 5) {
                    if let tag = message.actionTag {
                        Image(systemName: tag == "translate" ? "character.bubble" : "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tuning.prominentSolidFill ? Color.accentColor : .secondary)
                    }
                    Text(message.displayText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(
                    tuning.prominentSolidFill
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.34 : 0.18)
                        : (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    if tuning.controlBorderAlpha > 0.001 {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(tuning.controlBorderAlpha * 0.7), lineWidth: 0.55)
                    }
                }
            }
        }
    }

    private func assistantBlock(_ message: ConversationMessage) -> some View {
        AssistantMessageView(
            message: message,
            isCopied: copiedFeedbackID == message.id.uuidString,
            onCopy: { onCopyMessage(message) },
            onRetry: onRetry
        )
    }
}

private struct AssistantMessageView: View {
    let message: ConversationMessage
    let isCopied: Bool
    let onCopy: () -> Void
    let onRetry: () -> Void

    @State private var showReasoning = false
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if message.hasReasoning {
                reasoningDisclosure
            }

            if !message.displayText.isEmpty {
                StructuredText(markdown: message.displayText, syntaxExtensions: [.math])
                    .textual.structuredTextStyle(.default)
                    .textual.textSelection(.enabled)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if message.isStreaming && !message.hasReasoning {
                HStack(spacing: 8) {
                    BreathingDotsView()
                    Text("思考中")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if let errorMessage = message.errorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(errorMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("重试", action: onRetry)
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !message.isStreaming && !message.displayText.isEmpty {
                HStack(spacing: 10) {
                    Button(action: onCopy) {
                        HStack(spacing: 3.5) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(isCopied ? "已复制" : "复制")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(isCopied ? .green : .secondary)
                    }
                    .buttonStyle(.plain)

                    if let usage = message.usage {
                        Text("\(usage.totalTokens) tok")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .opacity(isHovering || isCopied ? 1.0 : 0.45)
                .animation(.easeOut(duration: 0.16), value: isHovering)
            }
        }
        .padding(.horizontal, 2)
        .onHover { hovering in
            isHovering = hovering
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
                        .foregroundStyle(.secondary)
                    Text(message.isStreaming && message.displayText.isEmpty ? "正在思考…" : "思考过程")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.22), in: Capsule())
                .overlay {
                    LiquidGlassRim(shape: Capsule())
                        .opacity(0.45)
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
                    .background(colorScheme == .dark ? Color.black.opacity(0.20) : Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        LiquidGlassRim(shape: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .opacity(0.45)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }
}
