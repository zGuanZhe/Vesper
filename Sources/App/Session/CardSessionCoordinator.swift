import AppKit
import Foundation
import Observation
import VesperCore

@Observable
@MainActor
final class CardSessionCoordinator {
    let windowID: UUID = UUID()
    let settingsStore: SettingsStore
    let sessionStore: any SessionStoreProtocol
    var actionRegistry: ActionRegistry
    let speechInput = NativeSpeechInputController()
    let livePreview = ComputerUseLivePreviewMonitor()

    // MARK: - Observable Session State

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

    // MARK: - Typed Outbound Seams

    @ObservationIgnored var onWindowAction: ((CardWindowAction) -> Void)?
    @ObservationIgnored var onCompanionEvent: ((CompanionSessionEvent) -> Void)?
    @ObservationIgnored var onRequestCaptureScreenForSend: (() async -> ImageAttachment?)?

    // MARK: - Non-Observed Internal Execution State

    @ObservationIgnored var streamTask: Task<Void, Never>?
    @ObservationIgnored var flushTask: Task<Void, Never>?
    @ObservationIgnored var feedbackTask: Task<Void, Never>?
    @ObservationIgnored var pendingContentDelta: String = ""
    @ObservationIgnored var pendingReasoningDelta: String = ""
    @ObservationIgnored var streamingMessageID: UUID?
    @ObservationIgnored var moodFilter = CompanionMoodFilter()
    @ObservationIgnored var lastDistilledSessionSignature: String?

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
                self?.emitCompanion(.bargeIn)
            }
        }
        refreshRecentSessions()
    }

    // MARK: - Seam Emitters

    func emitWindow(_ action: CardWindowAction) {
        onWindowAction?(action)
    }

    func emitCompanion(_ event: CompanionSessionEvent) {
        onCompanionEvent?(event)
    }

    // MARK: - Derived UI State

    var hasLivePreviewCard: Bool {
        guard !isBranchWindow, sessionBackend == .antigravity else { return false }
        return isComputerUseExecuting || livePreview.latestFrame != nil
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

    // MARK: - Engine & Model Switching

    func switchBackend(_ backend: ChatBackendKind) {
        guard !isStreaming else { return }
        settingsStore.settings.chatBackend = backend
        if sessionBackend != backend {
            sessionBackend = backend
            externalSessionID = nil
            isAwaitingManualTakeover = false
            livePreview.clear()
            AntigravityWarmSessionPool.shared.invalidate(sessionKey: windowID)
        }
        if backend == .antigravity {
            prewarmAntigravityIfNeeded()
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

    func toggleAutoScreenCapture() {
        settingsStore.settings.autoAttachScreenOnSend.toggle()
        errorMessage = nil
    }

    func togglePin() {
        isPinned.toggle()
        emitWindow(.pinChanged(isPinned))
    }

    func updateExternalFrontmostContext(_ contextSummary: String?) {
        let trimmed = contextSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            lastExternalAppContext = trimmed
        }
    }

    // MARK: - Lifecycle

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
            emitWindow(.focusComposer)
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
            emitWindow(.dismiss)
        }
    }

    func cancelAndCleanupForClose() {
        flushBufferedDeltas()
        cancelStreamInternal()
        livePreview.stop()
        emitCompanion(.streamingChanged(false))
        persistCurrentSession()
        phase = .hidden
    }

    func resetSessionState() {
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

    // MARK: - Actions, Clipboard & Composer Submission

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
        showTransientFeedback(key: feedbackKey, durationMs: 1200)
    }

    func showTransientFeedback(key: String, durationMs: Int = 1200) {
        copiedFeedbackID = key
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled else { return }
            if self?.copiedFeedbackID == key {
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
            displayText: "已完成，继续",
            promptText: "我这边已经处理好啦，请你看看当前界面状态，接着完成剩下的步骤喔。",
            actionTag: "computer_use",
            attachedQuote: nil,
            attachedImage: nil,
            modelOverride: nil
        )
    }

    func sendComposerQuestion() {
        guard !isStreaming && !isCapturingFullScreen else { return }

        let manualImage = pendingImage
        let plan = ComposerSendRouter.plan(
            ComposerSubmissionInput(
                rawText: composerText,
                hasManualImage: manualImage != nil,
                isAutoScreenCaptureEnabled: isAutoScreenCaptureEnabled,
                hasExistingMessages: !messages.isEmpty,
                hasInheritedMessages: !(branchMetadata?.inheritedMessages.isEmpty ?? true),
                contextText: context?.trimmedText,
                subSelectionText: subSelection?.text,
                activeVideoURL: activeVideoURL
            )
        )

        switch plan {
        case .noop:
            return

        case .summarizeVideo:
            summarizeCurrentVideo()

        case .fetchVideoFrameAndAsk(let videoURL, let frameSeconds, let displayText, let promptText, let quote):
            composerText = ""
            subSelection = nil
            isFetchingVideo = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let frame = await MoonDigestBridge.fetchFrameViaWebSocket(url: videoURL, at: frameSeconds)
                self.isFetchingVideo = false
                self.sendTurn(
                    displayText: displayText,
                    promptText: promptText,
                    actionTag: nil,
                    attachedQuote: quote,
                    attachedImage: frame,
                    modelOverride: nil
                )
            }

        case .sendTurn(let displayText, let promptText, let actionTag, let quote, let promoteToAGY, let requiresAutoScreen, let detectedURL):
            if promoteToAGY && sessionBackend != .antigravity {
                sessionBackend = .antigravity
                externalSessionID = nil
            }
            if let detectedURL {
                activeVideoURL = detectedURL
            }
            composerText = ""
            subSelection = nil
            pendingImage = nil

            if requiresAutoScreen, let captureHandler = onRequestCaptureScreenForSend {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let captured = await captureHandler()
                    self.sendTurn(
                        displayText: displayText,
                        promptText: promptText,
                        actionTag: actionTag,
                        attachedQuote: quote,
                        attachedImage: captured,
                        modelOverride: nil
                    )
                }
                return
            }

            sendTurn(
                displayText: displayText,
                promptText: promptText,
                actionTag: actionTag,
                attachedQuote: quote,
                attachedImage: manualImage,
                modelOverride: nil
            )
        }
    }
}
