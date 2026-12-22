import AppKit
import Foundation
import Observation
import GlintCore

@Observable
@MainActor
final class CardSessionCoordinator {
    let windowID: UUID = UUID()
    let settingsStore: SettingsStore
    let sessionStore: any SessionStoreProtocol
    var actionRegistry: ActionRegistry

    var phase: CardDisplayPhase = .hidden
    var sessionID: UUID = UUID()
    var branchMetadata: BranchMetadata?
    var isInheritedHistoryExpanded: Bool = false
    var context: CapturedContext?
    var isContextExpanded: Bool = true
    var pendingImage: ImageAttachment?
    var isCapturingFullScreen: Bool = false
    var isExtractingAttachmentOCR: Bool = false
    var messages: [ConversationMessage] = []
    var subSelection: SubSelection?
    var composerText: String = ""
    var isPinned: Bool = false
    var isRecognizingOCR: Bool = false
    var errorMessage: String?
    var copiedFeedbackID: String?
    var recentSessions: [ConversationSession] = []

    var onRequestDismiss: (() -> Void)?
    var onRequestFocusComposer: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onPinChanged: ((Bool) -> Void)?
    var onRequestBranch: ((BranchLaunchRequest) -> Void)?
    var onRequestCaptureFullScreen: (() -> Void)?

    private var streamTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var pendingContentDelta: String = ""
    private var pendingReasoningDelta: String = ""
    private var streamingMessageID: UUID?

    init(
        settingsStore: SettingsStore = .shared,
        sessionStore: any SessionStoreProtocol = InMemorySessionStore(capacity: 10),
        actionRegistry: ActionRegistry = ActionRegistry()
    ) {
        self.settingsStore = settingsStore
        self.sessionStore = sessionStore
        self.actionRegistry = actionRegistry
        self.isPinned = settingsStore.settings.pinnedByDefault
    }

    var isStreaming: Bool {
        phase == .streaming
    }

    var snapshot: CardContextSnapshot {
        CardContextSnapshot(
            context: context,
            subSelection: subSelection,
            latestAnswerText: messages.last(where: { $0.role == .assistant })?.displayText,
            isStreaming: isStreaming
        )
    }

    var availableActions: [any CardActionProtocol] {
        actionRegistry.availableActions(for: snapshot)
    }

    var activeModelDisplay: String {
        settingsStore.settings.effectiveModel(forVision: false)
    }

    var activeVisionModelDisplay: String {
        settingsStore.settings.effectiveModel(forVision: true)
    }

    var hasPreviousSessionToRestore: Bool {
        !hasActiveContent && !recentSessions.isEmpty
    }

    var hasActiveContent: Bool {
        (context?.hasText ?? false)
            || (context?.hasImage ?? false)
            || pendingImage != nil
            || !messages.isEmpty
            || branchMetadata != nil
    }

    var isBranchWindow: Bool {
        branchMetadata != nil
    }

    var canSendInCurrent: Bool {
        !isStreaming && (!composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pendingImage != nil)
    }

    /// Branching makes sense whenever the card already has context/messages (or a sub-selection),
    /// and the user has either typed a question or highlighted a concept to fork.
    var showBranchButton: Bool {
        hasActiveContent || subSelection != nil
    }

    var shouldBranchSubSelectionByDefault: Bool {
        !messages.isEmpty || subSelection?.origin == .answer
    }

    var canTriggerBranch: Bool {
        let hasTyped = !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return showBranchButton && (hasTyped || subSelection != nil || pendingImage != nil)
    }

    // MARK: - Lifecycle & Inputs

    func prepareForOpen() {
        errorMessage = nil
        if phase == .hidden {
            if !hasActiveContent {
                phase = .ready
                isContextExpanded = true
            } else if !messages.isEmpty {
                phase = isStreaming ? .streaming : .conversing
            } else {
                phase = .contextAttached
            }
            if !settingsStore.settings.restoreLastSessionOnReopen && !isStreaming {
                resetSessionState()
            }
        }
        refreshRecentSessions()
    }

    func markHidden() {
        persistCurrentSession()
        if !isStreaming {
            phase = .hidden
        }
    }

    func receiveExternalSelection(_ incoming: CapturedContext) {
        let trimmed = incoming.trimmedText
        guard !trimmed.isEmpty else { return }
        errorMessage = nil

        // Preserve active conversations by attaching external drags as quote chips above the composer.
        if !messages.isEmpty || isStreaming {
            subSelection = SubSelection(text: trimmed, origin: .externalApp)
            return
        }

        context = incoming
        isContextExpanded = true
        subSelection = nil
        phase = .contextAttached
    }

    func beginOCRCaptureState() {
        cancelStreamInternal()
        persistCurrentSession()
        sessionID = UUID()
        messages = []
        subSelection = nil
        composerText = ""
        errorMessage = nil
        context = nil
        isContextExpanded = true
        isRecognizingOCR = true
        phase = .contextAttached
    }

    func finishOCRCapture(text: String, imageData: Data?) {
        isRecognizingOCR = false
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "未在选区内识别到文字，可重试截图或直接输入提问。"
            phase = .ready
            return
        }
        errorMessage = nil
        context = CapturedContext(
            origin: .screenOCR,
            text: trimmed,
            imageData: imageData,
            imageMIMEType: imageData == nil ? nil : "image/png"
        )
        isContextExpanded = true
        subSelection = nil
        phase = .contextAttached
    }

    func cancelOCRCapture() {
        isRecognizingOCR = false
        if !hasActiveContent {
            phase = .ready
        }
    }

    func receiveOwnWindowSelection(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Avoid showing a redundant chip when the user merely clicks/selects the entire attached context.
        if messages.isEmpty, let ctxText = context?.trimmedText, trimmed == ctxText {
            return
        }

        let surrounding: String?
        if let lastAnswer = messages.last(where: { $0.role == .assistant })?.displayText,
           lastAnswer.contains(trimmed) {
            surrounding = lastAnswer
            subSelection = SubSelection(text: trimmed, surroundingText: surrounding, origin: .answer)
        } else if let ctxText = context?.trimmedText, ctxText.contains(trimmed) {
            subSelection = SubSelection(text: trimmed, surroundingText: ctxText, origin: .context)
        } else {
            subSelection = SubSelection(text: trimmed, origin: .answer)
        }
    }

    func clearContext() {
        context = nil
        if subSelection?.origin == .context {
            subSelection = nil
        }
        if messages.isEmpty {
            phase = .ready
        }
    }

    func clearSubSelection() {
        subSelection = nil
    }

    func attachFullScreenImage(_ attachment: ImageAttachment) {
        errorMessage = nil
        pendingImage = attachment
        if phase == .hidden || phase == .ready {
            phase = .contextAttached
        }
    }

    func clearPendingImage() {
        pendingImage = nil
        if context == nil && messages.isEmpty {
            phase = .ready
        }
    }

    func extractOCRFromPendingImage() {
        guard let image = pendingImage, !isExtractingAttachmentOCR else { return }
        isExtractingAttachmentOCR = true
        errorMessage = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isExtractingAttachmentOCR = false }
            do {
                let text = try await ScreenOCRService.recognizeText(from: image.data)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    self.errorMessage = "未在这张截图中识别到文字。"
                    return
                }
                self.context = CapturedContext(
                    origin: .screenOCR,
                    text: trimmed,
                    imageData: image.data,
                    imageMIMEType: image.mimeType
                )
                self.isContextExpanded = true
                if self.messages.isEmpty {
                    self.phase = .contextAttached
                }
            } catch {
                self.errorMessage = "截图识字失败：\(error.localizedDescription)"
            }
        }
    }

    func togglePin() {
        isPinned.toggle()
        onPinChanged?(isPinned)
    }

    // MARK: - Actions & Sending

    func triggerAction(_ action: any CardActionProtocol) {
        guard let command = action.makeCommand(for: snapshot, settings: settingsStore.settings) else {
            return
        }
        switch command {
        case .copy(let text):
            copyToPasteboard(text, feedbackKey: action.id)
        case .runPrompt(let displayLabel, let actionTag, let prompt, let attachedQuote, let modelOverride):
            subSelection = nil
            sendTurn(
                displayText: displayLabel,
                promptText: prompt,
                actionTag: actionTag,
                attachedQuote: attachedQuote,
                modelOverride: modelOverride
            )
        }
    }

    func copyToPasteboard(_ text: String, feedbackKey: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        copiedFeedbackID = feedbackKey
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if self?.copiedFeedbackID == feedbackKey {
                self?.copiedFeedbackID = nil
            }
        }
    }

    func copyContextOrLatestAnswer() {
        if let ctx = context?.trimmedText, !ctx.isEmpty {
            copyToPasteboard(ctx, feedbackKey: "header.copy")
        } else if let answer = messages.last(where: { $0.role == .assistant })?.displayText, !answer.isEmpty {
            copyToPasteboard(answer, feedbackKey: "header.copy")
        }
    }

    func sendComposerQuestion() {
        let typed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let image = pendingImage
        guard !typed.isEmpty || image != nil else { return }
        guard !isStreaming else { return }

        let question = typed.isEmpty ? "请简要说明这张屏幕截图的内容。" : typed
        let quote = subSelection?.text
        let includeContext = (messages.isEmpty && (branchMetadata?.inheritedMessages.isEmpty ?? true)) ? context?.trimmedText : nil
        let prompt = PromptTemplates.questionPrompt(
            question: question,
            context: includeContext,
            attachedQuote: quote
        )

        composerText = ""
        subSelection = nil
        pendingImage = nil

        sendTurn(
            displayText: question,
            promptText: prompt,
            actionTag: nil,
            attachedQuote: quote,
            attachedImage: image,
            modelOverride: nil
        )
    }

    func sendBranchFromComposer() {
        let question = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = subSelection
        let image = pendingImage
        guard !question.isEmpty || quote != nil || image != nil else { return }

        let inheritedHistory = fullHistorySnapshotForBranch()
        let nextDepth = (branchMetadata?.depth ?? 0) + 1
        let anchor = quote?.text ?? (question.isEmpty ? image?.label : question)

        let displayText: String
        let promptText: String
        let actionTag: String?
        let attachedQuote: String?

        if !question.isEmpty {
            let includeRootContext = inheritedHistory.isEmpty ? context?.trimmedText : nil
            displayText = question
            promptText = PromptTemplates.questionPrompt(
                question: question,
                context: includeRootContext,
                attachedQuote: quote?.text
            )
            actionTag = nil
            attachedQuote = quote?.text
        } else if let quote {
            displayText = "解释"
            promptText = PromptTemplates.explainPrompt(
                text: quote.text,
                surrounding: quote.surroundingText
            )
            actionTag = "explain"
            attachedQuote = quote.text
        } else if image != nil {
            displayText = "分析截图"
            promptText = "请简要说明这张屏幕截图的内容。"
            actionTag = nil
            attachedQuote = nil
        } else {
            return
        }

        // Leave parent conversation untouched; only clear parent's transient composer, sub-selection & pending image.
        composerText = ""
        subSelection = nil
        pendingImage = nil

        let metadata = BranchMetadata(
            parentSessionID: sessionID,
            depth: nextDepth,
            anchorLabel: anchor,
            inheritedMessages: inheritedHistory
        )
        let request = BranchLaunchRequest(
            metadata: metadata,
            inheritedContext: context,
            displayText: displayText,
            promptText: promptText,
            actionTag: actionTag,
            attachedQuote: attachedQuote,
            attachedImage: image
        )
        onRequestBranch?(request)
    }

    func branchTranslateSubSelection() {
        guard let quote = subSelection else { return }
        let inheritedHistory = fullHistorySnapshotForBranch()
        let nextDepth = (branchMetadata?.depth ?? 0) + 1
        let prompt = PromptTemplates.translatePrompt(
            text: quote.text,
            preferredLanguage: settingsStore.settings.preferredTranslationLanguage,
            surrounding: quote.surroundingText
        )
        subSelection = nil

        let metadata = BranchMetadata(
            parentSessionID: sessionID,
            depth: nextDepth,
            anchorLabel: quote.text,
            inheritedMessages: inheritedHistory
        )
        let request = BranchLaunchRequest(
            metadata: metadata,
            inheritedContext: context,
            displayText: "翻译",
            promptText: prompt,
            actionTag: "translate",
            attachedQuote: quote.text
        )
        onRequestBranch?(request)
    }

    func branchExplainSubSelection() {
        guard let quote = subSelection else { return }
        let inheritedHistory = fullHistorySnapshotForBranch()
        let nextDepth = (branchMetadata?.depth ?? 0) + 1
        let prompt = PromptTemplates.explainPrompt(text: quote.text, surrounding: quote.surroundingText)
        subSelection = nil

        let metadata = BranchMetadata(
            parentSessionID: sessionID,
            depth: nextDepth,
            anchorLabel: quote.text,
            inheritedMessages: inheritedHistory
        )
        let request = BranchLaunchRequest(
            metadata: metadata,
            inheritedContext: context,
            displayText: "解释",
            promptText: prompt,
            actionTag: "explain",
            attachedQuote: quote.text
        )
        onRequestBranch?(request)
    }

    func bootstrapAsBranch(from request: BranchLaunchRequest) {
        cancelStreamInternal()
        sessionID = UUID()
        branchMetadata = request.metadata
        isInheritedHistoryExpanded = false
        context = request.inheritedContext
        isContextExpanded = false
        messages = []
        subSelection = nil
        composerText = ""
        errorMessage = nil
        isRecognizingOCR = false

        sendTurn(
            displayText: request.displayText,
            promptText: request.promptText,
            actionTag: request.actionTag,
            attachedQuote: request.attachedQuote,
            attachedImage: request.attachedImage,
            modelOverride: nil
        )
    }

    private func fullHistorySnapshotForBranch() -> [ConversationMessage] {
        var combined: [ConversationMessage] = branchMetadata?.inheritedMessages ?? []
        let settled = messages.compactMap { msg -> ConversationMessage? in
            if msg.role == .assistant && msg.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return nil
            }
            var copy = msg
            copy.isStreaming = false
            return copy
        }
        combined.append(contentsOf: settled)
        return combined
    }

    func retryLastTurn() {
        guard !isStreaming else { return }
        guard let lastUser = messages.last(where: { $0.role == .user }) else { return }
        if let last = messages.last, last.role == .assistant {
            messages.removeLast()
        }
        errorMessage = nil
        startAssistantStream(modelOverride: nil, forMessages: messages)
        _ = lastUser
    }

    func stopStreaming() {
        guard isStreaming else { return }
        flushBufferedDeltas()
        cancelStreamInternal()
        if let id = streamingMessageID, let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].isStreaming = false
        }
        streamingMessageID = nil
        phase = messages.isEmpty ? (context == nil ? .ready : .contextAttached) : .conversing
        persistCurrentSession()
    }

    func startNewConversation() {
        cancelStreamInternal()
        persistCurrentSession()
        resetSessionState()
        onRequestFocusComposer?()
    }

    func restoreLatestSession() {
        guard let last = recentSessions.first else { return }
        cancelStreamInternal()
        sessionID = last.id
        context = last.context
        messages = last.messages
        isContextExpanded = last.messages.isEmpty
        subSelection = nil
        errorMessage = nil
        phase = last.messages.isEmpty ? (last.context == nil ? .ready : .contextAttached) : .conversing
        onRequestFocusComposer?()
    }

    func handleEscape() {
        let outcome = CardEscapePolicy.resolve(
            isStreaming: isStreaming,
            composerText: composerText,
            hasSubSelection: subSelection != nil,
            hasAttachment: pendingImage != nil
        )
        switch outcome {
        case .cancelStreaming:
            stopStreaming()
        case .clearComposer:
            composerText = ""
        case .clearSubSelection:
            subSelection = nil
        case .clearAttachment:
            clearPendingImage()
        case .dismiss:
            persistCurrentSession()
            onRequestDismiss?()
        }
    }

    // MARK: - Internal Streaming Pipeline

    private func sendTurn(
        displayText: String,
        promptText: String,
        actionTag: String?,
        attachedQuote: String?,
        attachedImage: ImageAttachment? = nil,
        modelOverride: String?
    ) {
        cancelStreamInternal()
        errorMessage = nil

        if context != nil {
            // Collapse context into a sleek header capsule once conversation starts.
            isContextExpanded = false
        }

        var parts: [ContentPart] = [.text(promptText)]
        if let attachedImage {
            parts.append(.image(data: attachedImage.data, mimeType: attachedImage.mimeType))
        }

        let userMessage = ConversationMessage(
            role: .user,
            displayText: displayText,
            parts: parts,
            actionTag: actionTag,
            attachedQuote: attachedQuote
        )
        messages.append(userMessage)
        startAssistantStream(modelOverride: modelOverride, forMessages: messages)
    }

    private func startAssistantStream(modelOverride: String?, forMessages history: [ConversationMessage]) {
        let assistant = ConversationMessage(role: .assistant, displayText: "", isStreaming: true)
        messages.append(assistant)
        let targetID = assistant.id
        streamingMessageID = targetID
        pendingContentDelta = ""
        pendingReasoningDelta = ""
        phase = .streaming

        let systemPrompt = PromptTemplates.systemPrompt(override: settingsStore.settings.systemPromptOverride)
        let fullMessages = (branchMetadata?.inheritedMessages ?? []) + history
        let containsImage = fullMessages.contains { msg in
            msg.parts.contains { part in
                if case .image = part { return true }
                return false
            }
        }
        let model = modelOverride ?? settingsStore.settings.effectiveModel(forVision: containsImage)
        let request = ChatRequest(
            model: model,
            systemPrompt: systemPrompt,
            messages: fullMessages
        )
        let provider = settingsStore.makeProvider()

        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for try await event in provider.stream(request: request) {
                    guard !Task.isCancelled else { break }
                    switch event {
                    case .reasoningDelta(let delta):
                        self.pendingReasoningDelta.append(contentsOf: delta)
                        self.scheduleFlush()
                    case .contentDelta(let delta):
                        self.pendingContentDelta.append(contentsOf: delta)
                        self.scheduleFlush()
                    case .usage(let usage):
                        if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                            self.messages[idx].usage = usage
                        }
                    case .finished:
                        break
                    }
                }
                self.flushBufferedDeltas()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                }
                self.streamingMessageID = nil
                self.phase = .conversing
                self.persistCurrentSession()
            } catch let aiError as AIError where aiError == .cancelled {
                self.flushBufferedDeltas()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                }
                self.streamingMessageID = nil
                self.phase = .conversing
                self.persistCurrentSession()
            } catch {
                self.flushBufferedDeltas()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                    self.messages[idx].errorMessage = error.localizedDescription
                }
                self.errorMessage = error.localizedDescription
                self.streamingMessageID = nil
                self.phase = .conversing
            }
        }
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            // Coalesce high-frequency SSE tokens (~30Hz) for butter-smooth Markdown layout.
            try? await Task.sleep(for: .milliseconds(33))
            guard let self else { return }
            self.flushTask = nil
            self.flushBufferedDeltas()
        }
    }

    private func flushBufferedDeltas() {
        flushTask?.cancel()
        flushTask = nil
        guard let targetID = streamingMessageID,
              let idx = messages.firstIndex(where: { $0.id == targetID }) else {
            pendingContentDelta = ""
            pendingReasoningDelta = ""
            return
        }
        if !pendingReasoningDelta.isEmpty {
            messages[idx].reasoning.append(contentsOf: pendingReasoningDelta)
            pendingReasoningDelta = ""
        }
        if !pendingContentDelta.isEmpty {
            messages[idx].displayText.append(contentsOf: pendingContentDelta)
            pendingContentDelta = ""
        }
    }

    private func cancelStreamInternal() {
        streamTask?.cancel()
        streamTask = nil
        flushTask?.cancel()
        flushTask = nil
    }

    func cancelAndCleanupForClose() {
        flushBufferedDeltas()
        cancelStreamInternal()
        persistCurrentSession()
        phase = .hidden
    }

    private func resetSessionState() {
        sessionID = UUID()
        branchMetadata = nil
        isInheritedHistoryExpanded = false
        context = nil
        isContextExpanded = true
        pendingImage = nil
        isExtractingAttachmentOCR = false
        messages = []
        subSelection = nil
        composerText = ""
        errorMessage = nil
        isRecognizingOCR = false
        streamingMessageID = nil
        phase = .ready
    }

    private func persistCurrentSession() {
        guard hasActiveContent else { return }
        let snapshot = ConversationSession(
            id: sessionID,
            context: context,
            messages: messages.map {
                var copy = $0
                copy.isStreaming = false
                return copy
            },
            updatedAt: Date()
        )
        Task { [sessionStore] in
            await sessionStore.save(snapshot)
            let recent = await sessionStore.recent(limit: 5)
            await MainActor.run {
                self.recentSessions = recent
            }
        }
    }

    private func refreshRecentSessions() {
        Task { [sessionStore] in
            let recent = await sessionStore.recent(limit: 5)
            await MainActor.run {
                self.recentSessions = recent
            }
        }
    }

    #if DEBUG
    func applyMockState(_ state: MockCardState) {
        cancelStreamInternal()
        isRecognizingOCR = false
        errorMessage = nil
        composerText = ""

        let sampleOCR = """
        底层玻璃：GlassCardPanel.swift 切为 NSGlassEffectView.style = .clear，并在 macOS 27+ 开启 effectIsInteractive = true；外框圆角 26pt，同心内槽 14pt。
        这段示例用于直接对比清透液态玻璃在不同壁纸与代码文字上方的柔和模糊度、对比度与边缘折射观感。
        """

        switch state {
        case .ready:
            resetSessionState()
        case .ocrText:
            context = CapturedContext(origin: .screenOCR, text: sampleOCR)
            isContextExpanded = true
            messages = []
            subSelection = nil
            phase = .contextAttached
        case .conversation:
            context = CapturedContext(origin: .screenOCR, text: sampleOCR)
            isContextExpanded = false
            subSelection = nil
            messages = [
                ConversationMessage(
                    role: .user,
                    displayText: "解释这段设计思路",
                    actionTag: "explain"
                ),
                ConversationMessage(
                    role: .assistant,
                    displayText: """
                    核心是在**通透感**和**可读性**之间找平衡：

                    - **底层柔化**：纯 `.clear` 几乎没有模糊，背景文字会直接穿透干扰阅读；垫一层薄 `NSVisualEffectView` 可按滑块精确控制模糊度。
                    - **避免双层描边**：外框保留系统原生镜面亮边，去掉手动重复叠加的粗白边框。
                    - **公式测试**：当折射偏移 $n_1 \\sin \\theta_1 = n_2 \\sin \\theta_2$ 时，边缘高光最接近物理玻璃。

                    ```swift
                    glassView.style = .clear
                    glassView.cornerRadius = 26
                    ```
                    """,
                    reasoning: "先对比用户截图里 Spotlight 的柔和模糊度，再解释为什么纯 .clear 叠加双边框会显得杂乱。",
                    usage: TokenUsage(promptTokens: 128, completionTokens: 96),
                    isStreaming: false
                )
            ]
            phase = .conversing
        case .subSelection:
            applyMockState(.conversation)
            subSelection = SubSelection(
                text: "effectIsInteractive",
                surroundingText: sampleOCR,
                origin: .answer
            )
        }
    }
    #endif
}
