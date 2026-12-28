import AppKit
import Foundation
import Observation
import VesperCore

struct TurnCompletionInfo: Sendable {
    let durationSeconds: TimeInterval
    let backend: ChatBackendKind
    let wasSubstantive: Bool
    let actionTag: String?
}

@Observable
@MainActor
final class CardSessionCoordinator {
    let windowID: UUID = UUID()
    let settingsStore: SettingsStore
    let sessionStore: any SessionStoreProtocol
    var actionRegistry: ActionRegistry
    let speechInput = NativeSpeechInputController()
    let livePreview = ComputerUseLivePreviewMonitor()

    var phase: CardDisplayPhase = .hidden
    var sessionID: UUID = UUID()
    var sessionBackend: ChatBackendKind = .openAICompatible
    var externalSessionID: String?
    var sessionTitle: String?
    var isSessionPinned: Bool = false
    var branchMetadata: BranchMetadata?
    var isInheritedHistoryExpanded: Bool = false
    var context: CapturedContext?
    var isContextExpanded: Bool = true
    var pendingImage: ImageAttachment?
    var isCapturingFullScreen: Bool = false
    var isFetchingVideo: Bool = false
    var activeVideoURL: String?
    var isExtractingAttachmentOCR: Bool = false
    var messages: [ConversationMessage] = []
    var subSelection: SubSelection?
    var composerText: String = ""
    var isPinned: Bool = false
    var isWindowFocused: Bool = true
    var isContentRevealed: Bool = true
    var isRecognizingOCR: Bool = false
    var errorMessage: String?
    var copiedFeedbackID: String?
    var recentSessions: [ConversationSession] = []
    var lastExternalAppContext: String?
    var activeToolActivity: ToolActivityEvent?
    var isComputerUseExecuting: Bool = false
    var showLivePreviewExpanded: Bool = true
    var isAwaitingManualTakeover: Bool = false

    var hasLivePreviewCard: Bool {
        guard !isBranchWindow, sessionBackend == .antigravity else { return false }
        return isComputerUseExecuting || livePreview.latestFrame != nil
    }

    var onRequestDismiss: (() -> Void)?
    var onRequestFocusComposer: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onPinChanged: ((Bool) -> Void)?
    var onRequestBranch: ((BranchLaunchRequest) -> Void)?
    var onRequestCaptureFullScreen: (() -> Void)?
    var onRequestToggleScreenCanvas: (() -> Void)?
    var onRequestSnipToPin: (() -> Void)?
    var onRequestCaptureScreenForSend: (() async -> ImageAttachment?)?
    var onStreamingStateChanged: ((Bool) -> Void)?
    var onAssistantDelta: ((String) -> Void)?
    var onCompanionMood: ((CompanionMood) -> Void)?
    var onAssistantFinished: (() -> Void)?
    var onTurnCompleted: ((TurnCompletionInfo) -> Void)?
    var onSpeechTurnBegan: ((String?) -> Void)?
    var onSpeechDelta: ((String, String?) -> Void)?
    var onSpeechTurnFinished: ((String?) -> Void)?
    var onBargeIn: (() -> Void)?

    private var streamTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var pendingContentDelta: String = ""
    private var pendingReasoningDelta: String = ""
    private var streamingMessageID: UUID?
    private var moodFilter = CompanionMoodFilter()
    private var lastDistilledSessionSignature: String?

    init(
        settingsStore: SettingsStore = .shared,
        sessionStore: any SessionStoreProtocol = InMemorySessionStore(capacity: 10),
        actionRegistry: ActionRegistry = ActionRegistry()
    ) {
        self.settingsStore = settingsStore
        self.sessionStore = sessionStore
        self.actionRegistry = actionRegistry
        self.isPinned = settingsStore.settings.pinnedByDefault
        self.sessionBackend = settingsStore.settings.chatBackend
        self.speechInput.onTranscriptUpdate = { [weak self] text in
            self?.composerText = text
        }
        self.speechInput.onListeningStateChanged = { [weak self] listening in
            if listening {
                self?.onBargeIn?()
            }
        }
        refreshRecentSessions()
    }

    func toggleVoiceDictation() {
        speechInput.toggleListening(existingComposerText: composerText)
    }

    func stopVoiceDictationIfActive() {
        speechInput.stopListening()
    }

    func toggleCompanionTTSMute() {
        if settingsStore.settings.ttsBackend == .off {
            settingsStore.settings.ttsBackend = .edgeTTS
        } else {
            onBargeIn?()
            settingsStore.settings.ttsBackend = .off
        }
    }

    var assistantDisplayName: String {
        if sessionBackend == .antigravity {
            return "Hiyori · AGY"
        }
        return settingsStore.settings.companionPersonaEnabled ? "Hiyori" : "Vesper"
    }

    var isAutoScreenCaptureEnabled: Bool {
        settingsStore.settings.autoAttachScreenOnSend
    }

    func toggleAutoScreenCapture() {
        settingsStore.settings.autoAttachScreenOnSend.toggle()
        errorMessage = nil
    }

    func updateExternalFrontmostContext(_ contextSummary: String?) {
        let trimmed = contextSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            lastExternalAppContext = trimmed
        }
    }

    func prewarmAntigravityIfNeeded() {
        guard sessionBackend == .antigravity, settingsStore.isAntigravityCLIInstalled else { return }
        let provider = settingsStore.makeAntigravityProvider(sessionKey: windowID)
        let config = provider.makeWorkerConfig(model: activeModelDisplay)
        let key = windowID
        let resumeID = externalSessionID
        Task.detached(priority: .utility) {
            AntigravityWarmSessionPool.shared.prewarm(
                sessionKey: key,
                config: config,
                resumeConversationID: resumeID
            )
        }
    }

    func switchBackend(_ backend: ChatBackendKind) {
        guard !isStreaming else { return }
        settingsStore.settings.chatBackend = backend
        if sessionBackend != backend {
            sessionBackend = backend
            // Switching backend inside an existing session starts a clean external thread ID.
            externalSessionID = nil
            isAwaitingManualTakeover = false
            livePreview.clear()
            AntigravityWarmSessionPool.shared.invalidate(sessionKey: windowID)
        }
        if backend == .antigravity {
            prewarmAntigravityIfNeeded()
        }
    }

    var activeModelDisplay: String {
        switch sessionBackend {
        case .openAICompatible:
            return settingsStore.settings.effectiveModel(forVision: false)
        case .antigravity:
            return settingsStore.settings.effectiveAntigravityModel
        }
    }

    var quickSwitchModels: [String] {
        switch sessionBackend {
        case .antigravity:
            var list = AntigravityProvider.curatedModels.map(\.id)
            let current = activeModelDisplay
            if !list.contains(current) { list.insert(current, at: 0) }
            return list
        case .openAICompatible:
            var list = settingsStore.availableModels.map(\.id)
            let current = activeModelDisplay
            if !list.contains(current) {
                list.insert(current, at: 0)
            }
            let vision = settingsStore.settings.visionModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !vision.isEmpty && !list.contains(vision) {
                list.append(vision)
            }
            for preset in ["deepseek-v4.1-flash", "glm-5.4", "minimax-m4", "hy4flash-free"] where !list.contains(preset) {
                list.append(preset)
            }
            return list
        }
    }

    func selectModel(_ modelID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch sessionBackend {
        case .openAICompatible:
            settingsStore.settings.defaultModel = trimmed
        case .antigravity:
            let prev = settingsStore.settings.effectiveAntigravityModel
            if settingsStore.settings.antigravityUseLeanCUAgent {
                settingsStore.settings.antigravityCUModel = trimmed
            } else {
                settingsStore.settings.antigravityModel = trimmed
            }
            if prev != trimmed {
                AntigravityWarmSessionPool.shared.invalidate(sessionKey: windowID)
                prewarmAntigravityIfNeeded()
            }
        }
    }

    func loadSession(_ session: ConversationSession) {
        cancelStreamInternal()
        persistCurrentSession()
        sessionID = session.id
        sessionBackend = session.backend
        externalSessionID = session.externalSessionID
        sessionTitle = session.title
        isSessionPinned = session.isPinned
        branchMetadata = nil
        isInheritedHistoryExpanded = false
        context = session.context
        messages = session.messages
        isContextExpanded = session.messages.isEmpty
        subSelection = nil
        pendingImage = nil
        errorMessage = nil
        phase = session.messages.isEmpty ? (session.context == nil ? .ready : .contextAttached) : .conversing
        onRequestFocusComposer?()
    }

    func togglePinSession(_ session: ConversationSession) {
        var updated = session
        updated.isPinned.toggle()
        if session.id == sessionID {
            isSessionPinned = updated.isPinned
        }
        Task { [sessionStore] in
            await sessionStore.save(updated)
            let list = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = list
            }
        }
    }

    func deleteSession(id: UUID) {
        if id == sessionID {
            cancelStreamInternal()
            onStreamingStateChanged?(false)
            resetSessionState()
        }
        Task { [sessionStore] in
            await sessionStore.delete(id: id)
            let updated = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = updated
            }
        }
    }

    func clearUnpinnedSessions() {
        let toDelete = recentSessions.filter { !$0.isPinned }.map(\.id)
        if !isSessionPinned && toDelete.contains(sessionID) {
            cancelStreamInternal()
            onStreamingStateChanged?(false)
            resetSessionState()
        }
        Task { [sessionStore] in
            for id in toDelete {
                await sessionStore.delete(id: id)
            }
            let updated = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = updated
            }
        }
    }

    func exportCurrentSessionMarkdown() {
        let current = makeSessionSnapshot()
        copyToPasteboard(current.exportAsMarkdown(assistantName: assistantDisplayName), feedbackKey: "header.export")
    }

    func copySessionMarkdown(_ session: ConversationSession) {
        let name = session.backend == .antigravity ? "Hiyori · AGY" : assistantDisplayName
        copyToPasteboard(session.exportAsMarkdown(assistantName: name), feedbackKey: "history.export.\(session.id.uuidString)")
    }

    func archiveCurrentSessionToObsidian() {
        let current = makeSessionSnapshot()
        archiveSessionToObsidian(current, feedbackKey: "header.archive")
    }

    func archiveSessionToObsidian(_ session: ConversationSession, feedbackKey: String? = nil) {
        let dir = settingsStore.settings.obsidianArchiveDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else {
            errorMessage = "请先在设置中填写 Obsidian 归档目录。"
            return
        }
        let name = session.backend == .antigravity ? "Hiyori · AGY" : assistantDisplayName
        do {
            _ = try ObsidianArchiver.archive(session: session, assistantName: name, directoryPath: dir)
            let key = feedbackKey ?? "history.archive.\(session.id.uuidString)"
            copiedFeedbackID = key
            feedbackTask?.cancel()
            feedbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                if self?.copiedFeedbackID == key {
                    self?.copiedFeedbackID = nil
                }
            }
        } catch {
            errorMessage = "归档到 Obsidian 失败：\(error.localizedDescription)"
        }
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

    var activeVisionModelDisplay: String {
        switch sessionBackend {
        case .antigravity:
            return activeModelDisplay
        case .openAICompatible:
            return settingsStore.settings.effectiveModel(forVision: true)
        }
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
        !isStreaming && !isCapturingFullScreen && (
            !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || pendingImage != nil
                || isAutoScreenCaptureEnabled
        )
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
                sessionBackend = settingsStore.settings.chatBackend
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
        if sessionBackend == .antigravity {
            prewarmAntigravityIfNeeded()
        }
        refreshRecentSessions()
    }

    func markHidden() {
        persistCurrentSession()
        distillMemoryToAgySoulIfNeeded()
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

        if let detected = VideoDigestHelper.detectMoonDigestTranscript(in: trimmed) {
            activeVideoURL = detected.url
            context = CapturedContext(
                origin: .videoTranscript,
                text: detected.body,
                sourceApp: SourceAppInfo(localizedName: detected.title ?? incoming.sourceApp?.displayName ?? "视频字幕")
            )
        } else {
            if let parsedURL = VideoDigestHelper.extractVideoURL(from: trimmed) {
                activeVideoURL = parsedURL.url
            }
            context = incoming
        }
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
        activeVideoURL = nil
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
        activeVideoURL = nil
        if subSelection?.origin == .context {
            subSelection = nil
        }
        if messages.isEmpty {
            phase = .ready
        }
    }

    /// Reads the current video via MoonDigest (clipboard Markdown/subtitles, direct Chrome WS hub,
    /// or latest Obsidian MoonDigest note) and starts a structured Hiyori video summary immediately.
    func summarizeCurrentVideo() {
        guard !isStreaming && !isFetchingVideo && !isCapturingFullScreen else { return }
        isFetchingVideo = true
        errorMessage = nil

        let typed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitURL = VideoDigestHelper.extractVideoURL(from: typed)?.url
            ?? VideoDigestHelper.extractVideoURL(from: context?.trimmedText ?? "")?.url
        let customQuestion: String? = (!typed.isEmpty && VideoDigestHelper.classifyVideoURL(typed) == nil)
            ? typed
            : nil
        let obsidianDir = settingsStore.settings.moonDigestObsidianDirectory

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isFetchingVideo = false }
            do {
                let payload = try await MoonDigestBridge.resolveVideoForSummary(
                    explicitURL: explicitURL,
                    moonDigestObsidianDir: obsidianDir
                )
                self.activeVideoURL = payload.url
                let badgeName = payload.title?.isEmpty == false ? payload.title! : payload.sourceLabel
                self.context = CapturedContext(
                    origin: .videoTranscript,
                    text: payload.transcriptText,
                    sourceApp: SourceAppInfo(localizedName: badgeName)
                )
                self.isContextExpanded = false
                self.composerText = ""

                let prompt = PromptTemplates.videoSummaryPrompt(
                    title: payload.title,
                    author: payload.author,
                    url: payload.url,
                    transcript: payload.transcriptText,
                    customQuestion: customQuestion
                )
                let displayLabel: String
                if let customQuestion {
                    displayLabel = customQuestion
                } else if let title = payload.title, !title.isEmpty {
                    displayLabel = "总结视频：\(title)"
                } else {
                    displayLabel = "总结当前视频（\(payload.sourceLabel)）"
                }

                self.sendTurn(
                    displayText: displayLabel,
                    promptText: prompt,
                    actionTag: "video_summary",
                    attachedQuote: nil,
                    attachedImage: nil,
                    modelOverride: nil
                )
            } catch {
                self.errorMessage = error.localizedDescription
            }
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

    func continueAfterManualTakeover() {
        guard !isStreaming else { return }
        isAwaitingManualTakeover = false
        sendTurn(
            displayText: "弄好啦，继续吧～",
            promptText: "我这边已经处理好啦，请你看看当前界面状态，接着完成剩下的步骤喔。",
            actionTag: "computer_use",
            attachedQuote: nil,
            attachedImage: nil,
            modelOverride: nil
        )
    }

    func sendComposerQuestion() {
        let rawTyped = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let manualImage = pendingImage
        let shouldAutoCapture = manualImage == nil && isAutoScreenCaptureEnabled
        guard !rawTyped.isEmpty || manualImage != nil || shouldAutoCapture else { return }
        guard !isStreaming && !isCapturingFullScreen else { return }

        // Support `/do <task>` shortcut from any mode to immediately engage AGY Computer Use.
        var typed = rawTyped
        var forcedActionTag: String? = nil
        if typed.lowercased().hasPrefix("/do ") || typed.lowercased() == "/do" {
            let stripped = String(typed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty else { return }
            typed = stripped
            forcedActionTag = "computer_use"
            if sessionBackend != .antigravity {
                sessionBackend = .antigravity
                externalSessionID = nil
            }
        }

        let question = typed.isEmpty ? "请看看当前屏幕画面，帮我简要说明或回答。" : typed
        let quote = subSelection?.text
        let includeContext = (messages.isEmpty && (branchMetadata?.inheritedMessages.isEmpty ?? true)) ? context?.trimmedText : nil

        // If user pasted a bare Bilibili/YouTube link or asked about a video link directly, route through MoonDigest!
        if manualImage == nil && !shouldAutoCapture && messages.isEmpty,
           VideoDigestHelper.extractVideoURL(from: typed) != nil,
           typed.count <= 260 {
            summarizeCurrentVideo()
            return
        }

        // If user asks about a visual moment (e.g. "看看 05:20 的画面") while discussing a video, try grabbing that frame via MoonDigest.
        if manualImage == nil && !shouldAutoCapture,
           let videoURL = activeVideoURL ?? VideoDigestHelper.extractVideoURL(from: context?.trimmedText ?? "")?.url,
           let frameSec = VideoDigestHelper.extractFrameTimestampSeconds(from: question) {
            let prompt = PromptTemplates.questionPrompt(
                question: question,
                context: includeContext,
                attachedQuote: quote
            )
            composerText = ""
            subSelection = nil
            isFetchingVideo = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let frame = await MoonDigestBridge.fetchFrameViaWebSocket(url: videoURL, at: frameSec)
                self.isFetchingVideo = false
                self.sendTurn(
                    displayText: question,
                    promptText: prompt,
                    actionTag: nil,
                    attachedQuote: quote,
                    attachedImage: frame,
                    modelOverride: nil
                )
            }
            return
        }

        let prompt: String
        if let includeContext,
           let detected = VideoDigestHelper.detectMoonDigestTranscript(in: includeContext) {
            activeVideoURL = detected.url ?? activeVideoURL
            prompt = PromptTemplates.videoSummaryPrompt(
                title: detected.title,
                author: detected.author,
                url: detected.url,
                transcript: detected.body,
                customQuestion: question
            )
        } else {
            prompt = PromptTemplates.questionPrompt(
                question: question,
                context: includeContext,
                attachedQuote: quote
            )
        }

        composerText = ""
        subSelection = nil
        pendingImage = nil

        if shouldAutoCapture, let captureHandler = onRequestCaptureScreenForSend {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let captured = await captureHandler()
                self.sendTurn(
                    displayText: question,
                    promptText: prompt,
                    actionTag: forcedActionTag,
                    attachedQuote: quote,
                    attachedImage: captured,
                    modelOverride: nil
                )
            }
            return
        }

        sendTurn(
            displayText: question,
            promptText: prompt,
            actionTag: forcedActionTag,
            attachedQuote: quote,
            attachedImage: manualImage,
            modelOverride: nil
        )
    }

    func sendBranchFromComposer() {
        let question = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = subSelection
        let manualImage = pendingImage
        let shouldAutoCapture = manualImage == nil && isAutoScreenCaptureEnabled && !question.isEmpty
        guard !question.isEmpty || quote != nil || manualImage != nil else { return }

        let inheritedHistory = fullHistorySnapshotForBranch()
        let nextDepth = (branchMetadata?.depth ?? 0) + 1
        let anchor = quote?.text ?? (question.isEmpty ? manualImage?.label : question)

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
        } else if manualImage != nil {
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

        if shouldAutoCapture, let captureHandler = onRequestCaptureScreenForSend {
            let inheritedContext = context
            Task { @MainActor [weak self] in
                guard let self else { return }
                let captured = await captureHandler()
                let request = BranchLaunchRequest(
                    metadata: metadata,
                    inheritedContext: inheritedContext,
                    displayText: displayText,
                    promptText: promptText,
                    actionTag: actionTag,
                    attachedQuote: attachedQuote,
                    attachedImage: captured
                )
                self.onRequestBranch?(request)
            }
            return
        }

        let request = BranchLaunchRequest(
            metadata: metadata,
            inheritedContext: context,
            displayText: displayText,
            promptText: promptText,
            actionTag: actionTag,
            attachedQuote: attachedQuote,
            attachedImage: manualImage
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
        activeToolActivity = nil
        isComputerUseExecuting = false
        livePreview.finishSessionKeepingLastFrame()
        if let id = streamingMessageID, let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].isStreaming = false
        }
        streamingMessageID = nil
        phase = messages.isEmpty ? (context == nil ? .ready : .contextAttached) : .conversing
        onStreamingStateChanged?(false)
        persistCurrentSession()
    }

    func startNewConversation(focusComposer: Bool = true) {
        cancelStreamInternal()
        persistCurrentSession()
        distillMemoryToAgySoulIfNeeded()
        AntigravityWarmSessionPool.shared.invalidate(sessionKey: windowID)
        resetSessionState()
        if sessionBackend == .antigravity {
            prewarmAntigravityIfNeeded()
        }
        if focusComposer {
            onRequestFocusComposer?()
        }
    }

    func restoreLatestSession() {
        guard let last = recentSessions.first else { return }
        loadSession(last)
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
        activeToolActivity = nil
        isComputerUseExecuting = false
        isAwaitingManualTakeover = false
        moodFilter = CompanionMoodFilter()
        phase = .streaming
        onStreamingStateChanged?(true)

        let latestActionTag = history.last(where: { $0.role == .user })?.actionTag
        let turnStartedAt = Date()
        stopVoiceDictationIfActive()
        onSpeechTurnBegan?(latestActionTag)
        // Daily translations always stay fast & pure on the OpenAI-compatible gateway.
        let effectiveBackend: ChatBackendKind = (latestActionTag == "translate") ? .openAICompatible : sessionBackend
        if effectiveBackend == .antigravity && !isBranchWindow {
            livePreview.startSession()
        }
        if latestActionTag != "translate" && settingsStore.settings.companionPersonaEnabled {
            // Subtle thoughtful head-tilt while waiting for the first tokens or reasoning.
            onCompanionMood?(.curious)
        }
        let soulSnapshot: AgySoulSnapshot? = (effectiveBackend == .openAICompatible && settingsStore.settings.syncAgySoulCard)
            ? AgySoulBridge.loadSnapshot()
            : nil
        let systemPrompt = PromptTemplates.systemPrompt(
            for: settingsStore.settings,
            actionTag: latestActionTag,
            soulSnapshot: soulSnapshot
        )
        let fullMessages = (branchMetadata?.inheritedMessages ?? []) + history
        let containsImage = fullMessages.contains { msg in
            msg.parts.contains { part in
                if case .image = part { return true }
                return false
            }
        }
        let model: String
        if let modelOverride {
            model = modelOverride
        } else if effectiveBackend == .antigravity {
            model = settingsStore.settings.effectiveAntigravityModel
        } else {
            model = settingsStore.settings.effectiveModel(forVision: containsImage)
        }
        let request = ChatRequest(
            model: model,
            systemPrompt: systemPrompt,
            messages: fullMessages,
            externalSessionID: effectiveBackend == .antigravity ? externalSessionID : nil,
            frontmostAppContext: effectiveBackend == .antigravity ? lastExternalAppContext : nil
        )
        let provider = settingsStore.makeProvider(for: effectiveBackend, sessionKey: windowID)

        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for try await event in provider.stream(request: request) {
                    guard !Task.isCancelled else { break }
                    switch event {
                    case .reasoningDelta(let delta):
                        self.pendingReasoningDelta.append(contentsOf: delta)
                        self.scheduleFlush()
                    case .toolActivity(let activity):
                        self.applyToolActivity(activity, toMessageID: targetID)
                    case .contentDelta(let delta):
                        if self.isComputerUseExecuting {
                            self.isComputerUseExecuting = false
                            self.activeToolActivity = nil
                        }
                        let filtered = self.moodFilter.push(delta)
                        for mood in filtered.moods {
                            self.onCompanionMood?(mood)
                        }
                        if !filtered.content.isEmpty {
                            self.pendingContentDelta.append(contentsOf: filtered.content)
                            self.onSpeechDelta?(filtered.content, latestActionTag)
                            self.scheduleFlush()
                        }
                    case .externalSessionID(let cid):
                        if !cid.isEmpty {
                            self.externalSessionID = cid
                        }
                    case .usage(let usage):
                        if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                            self.messages[idx].usage = usage
                        }
                    case .finished:
                        break
                    }
                }
                let tail = self.moodFilter.finish()
                if !tail.content.isEmpty {
                    self.pendingContentDelta.append(contentsOf: tail.content)
                    self.onSpeechDelta?(tail.content, latestActionTag)
                }
                self.flushBufferedDeltas()
                self.activeToolActivity = nil
                self.isComputerUseExecuting = false
                self.livePreview.finishSessionKeepingLastFrame()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                }
                self.streamingMessageID = nil
                self.phase = .conversing
                self.onStreamingStateChanged?(false)
                self.onAssistantFinished?()
                self.onSpeechTurnFinished?(latestActionTag)
                let finalText = self.messages.first(where: { $0.id == targetID })?.displayText ?? ""
                if effectiveBackend == .antigravity {
                    self.isAwaitingManualTakeover = AntigravityComputerUseProfile.detectManualTakeoverCue(in: finalText)
                }
                self.onTurnCompleted?(TurnCompletionInfo(
                    durationSeconds: max(0, Date().timeIntervalSince(turnStartedAt)),
                    backend: effectiveBackend,
                    wasSubstantive: latestActionTag != "translate" && finalText.count >= 24,
                    actionTag: latestActionTag
                ))
                self.persistCurrentSession()
            } catch let aiError as AIError where aiError == .cancelled {
                let tail = self.moodFilter.finish()
                if !tail.content.isEmpty {
                    self.pendingContentDelta.append(contentsOf: tail.content)
                    self.onSpeechDelta?(tail.content, latestActionTag)
                }
                self.flushBufferedDeltas()
                self.activeToolActivity = nil
                self.isComputerUseExecuting = false
                self.livePreview.finishSessionKeepingLastFrame()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                }
                self.streamingMessageID = nil
                self.phase = .conversing
                self.onStreamingStateChanged?(false)
                self.onAssistantFinished?()
                self.onSpeechTurnFinished?(latestActionTag)
                let finalText = self.messages.first(where: { $0.id == targetID })?.displayText ?? ""
                self.onTurnCompleted?(TurnCompletionInfo(
                    durationSeconds: max(0, Date().timeIntervalSince(turnStartedAt)),
                    backend: effectiveBackend,
                    wasSubstantive: latestActionTag != "translate" && finalText.count >= 24,
                    actionTag: latestActionTag
                ))
                self.persistCurrentSession()
            } catch {
                self.flushBufferedDeltas()
                self.activeToolActivity = nil
                self.isComputerUseExecuting = false
                self.livePreview.finishSessionKeepingLastFrame()
                if let idx = self.messages.firstIndex(where: { $0.id == targetID }) {
                    self.messages[idx].isStreaming = false
                    self.messages[idx].errorMessage = error.localizedDescription
                }
                self.errorMessage = error.localizedDescription
                self.streamingMessageID = nil
                self.phase = .conversing
                self.onStreamingStateChanged?(false)
            }
        }
    }

    private func applyToolActivity(_ activity: ToolActivityEvent, toMessageID targetID: UUID) {
        if let path = activity.screenshotPath {
            livePreview.ingestScreenshotFile(at: path)
        }
        if let idx = messages.firstIndex(where: { $0.id == targetID }) {
            if let stepIdx = messages[idx].toolSteps.firstIndex(where: { $0.id == activity.id }) {
                messages[idx].toolSteps[stepIdx] = activity
            } else {
                messages[idx].toolSteps.append(activity)
            }
        }

        switch activity.state {
        case .running:
            activeToolActivity = activity
            if activity.isComputerUse {
                isComputerUseExecuting = true
                if settingsStore.settings.companionPersonaEnabled {
                    onCompanionMood?(.curious)
                }
            }
        case .done, .error:
            if activeToolActivity?.id == activity.id {
                activeToolActivity = nil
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
            let chunk = pendingContentDelta
            messages[idx].displayText.append(contentsOf: chunk)
            pendingContentDelta = ""
            onAssistantDelta?(chunk)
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
        livePreview.stop()
        onStreamingStateChanged?(false)
        persistCurrentSession()
        phase = .hidden
    }

    private func resetSessionState() {
        sessionID = UUID()
        sessionBackend = settingsStore.settings.chatBackend
        externalSessionID = nil
        sessionTitle = nil
        isSessionPinned = false
        branchMetadata = nil
        isInheritedHistoryExpanded = false
        context = nil
        activeVideoURL = nil
        isContextExpanded = true
        pendingImage = nil
        isExtractingAttachmentOCR = false
        messages = []
        subSelection = nil
        composerText = ""
        errorMessage = nil
        isRecognizingOCR = false
        streamingMessageID = nil
        activeToolActivity = nil
        isComputerUseExecuting = false
        showLivePreviewExpanded = true
        isAwaitingManualTakeover = false
        livePreview.clear()
        phase = .ready
    }

    private func makeSessionSnapshot() -> ConversationSession {
        ConversationSession(
            id: sessionID,
            context: context,
            messages: messages.map {
                var copy = $0
                copy.isStreaming = false
                return copy
            },
            updatedAt: Date(),
            title: sessionTitle,
            backend: sessionBackend,
            externalSessionID: externalSessionID,
            isPinned: isSessionPinned,
            modelID: activeModelDisplay
        )
    }

    private func persistCurrentSession() {
        guard hasActiveContent else { return }
        guard settingsStore.settings.shouldPersistSession(for: sessionBackend, isPinned: isSessionPinned) else {
            return
        }
        let snapshot = makeSessionSnapshot()
        Task { [sessionStore] in
            await sessionStore.save(snapshot)
            let recent = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = recent
            }
        }
    }

    /// Quietly distills genuinely memorable personal facts or shared moments from Fast Gateway
    /// conversations and persists them into `agy-soul` via its official single-writer `memory-cli.mjs`.
    private func distillMemoryToAgySoulIfNeeded() {
        let cfg = settingsStore.settings
        guard cfg.companionPersonaEnabled,
              cfg.syncAgySoulCard,
              cfg.companionMemoryEnabled,
              sessionBackend == .openAICompatible,
              AgySoulBridge.isMemoryCLIAvailable(),
              let soul = AgySoulBridge.loadSnapshot(),
              let transcript = AgySoulBridge.buildTranscript(from: messages) else {
            return
        }

        let signature = "\(sessionID.uuidString)#\(messages.count)"
        guard signature != lastDistilledSessionSignature else { return }
        lastDistilledSessionSignature = signature

        let provider = settingsStore.makeProvider()
        let model = cfg.effectiveModel(forVision: false)
        let charID = soul.characterID
        let userID = soul.userID

        Task.detached(priority: .utility) {
            let req = ChatRequest(
                model: model,
                systemPrompt: AgySoulBridge.distillationSystemPrompt,
                messages: [ConversationMessage(role: .user, displayText: transcript)]
            )
            var responseText = ""
            do {
                for try await event in provider.stream(request: req) {
                    if case .contentDelta(let d) = event {
                        responseText.append(contentsOf: d)
                    }
                }
            } catch {
                return
            }
            let distilled = AgySoulBridge.parseDistilledJSON(responseText)
            if !distilled.isEmpty {
                AgySoulBridge.persistViaCLI(distilled, characterID: charID, userID: userID)
            }
        }
    }

    private func refreshRecentSessions() {
        Task { [sessionStore] in
            let recent = await sessionStore.recent(limit: 30)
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
