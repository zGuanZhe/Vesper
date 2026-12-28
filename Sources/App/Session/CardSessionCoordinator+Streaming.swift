import Foundation
import VesperCore

// MARK: - Streaming Execution, Coalescing & Computer Use Tool Activity

extension CardSessionCoordinator {
    func retryLastTurn() {
        guard !isStreaming else { return }
        guard messages.last(where: { $0.role == .user }) != nil else { return }
        if let last = messages.last, last.role == .assistant {
            messages.removeLast()
        }
        errorMessage = nil
        startAssistantStream(modelOverride: nil, forMessages: messages)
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
        emitCompanion(.streamingChanged(false))
        persistCurrentSession()
    }

    func sendTurn(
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

    func startAssistantStream(modelOverride: String?, forMessages history: [ConversationMessage]) {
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
        emitCompanion(.streamingChanged(true))

        let latestActionTag = history.last(where: { $0.role == .user })?.actionTag
        let turnStartedAt = Date()
        stopVoiceDictationIfActive()
        emitCompanion(.speechTurnBegan(actionTag: latestActionTag))

        // Daily translations always stay fast & pure on the OpenAI-compatible gateway.
        let effectiveBackend: ChatBackendKind = (latestActionTag == "translate") ? .openAICompatible : sessionBackend
        if effectiveBackend == .antigravity && !isBranchWindow {
            livePreview.startSession()
        }
        if latestActionTag != "translate" && settingsStore.settings.companionPersonaEnabled {
            emitCompanion(.mood(.curious))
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
                    self.handleStreamEvent(event, targetID: targetID, actionTag: latestActionTag)
                }
                self.finalizeCompletedStream(
                    targetID: targetID,
                    backend: effectiveBackend,
                    actionTag: latestActionTag,
                    startedAt: turnStartedAt,
                    detectTakeover: effectiveBackend == .antigravity
                )
            } catch let aiError as AIError where aiError == .cancelled {
                self.finalizeCompletedStream(
                    targetID: targetID,
                    backend: effectiveBackend,
                    actionTag: latestActionTag,
                    startedAt: turnStartedAt,
                    detectTakeover: false
                )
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
                self.emitCompanion(.streamingChanged(false))
            }
        }
    }

    private func handleStreamEvent(_ event: StreamEvent, targetID: UUID, actionTag: String?) {
        switch event {
        case .reasoningDelta(let delta):
            pendingReasoningDelta.append(contentsOf: delta)
            scheduleFlush()
        case .toolActivity(let activity):
            applyToolActivity(activity, toMessageID: targetID)
        case .contentDelta(let delta):
            if isComputerUseExecuting {
                isComputerUseExecuting = false
                activeToolActivity = nil
            }
            let filtered = moodFilter.push(delta)
            for mood in filtered.moods {
                emitCompanion(.mood(mood))
            }
            if !filtered.content.isEmpty {
                pendingContentDelta.append(contentsOf: filtered.content)
                emitCompanion(.speechDelta(filtered.content, actionTag: actionTag))
                scheduleFlush()
            }
        case .externalSessionID(let cid):
            if !cid.isEmpty {
                externalSessionID = cid
            }
        case .usage(let usage):
            if let idx = messages.firstIndex(where: { $0.id == targetID }) {
                messages[idx].usage = usage
            }
        case .finished:
            break
        }
    }

    private func finalizeCompletedStream(
        targetID: UUID,
        backend: ChatBackendKind,
        actionTag: String?,
        startedAt: Date,
        detectTakeover: Bool
    ) {
        let tail = moodFilter.finish()
        if !tail.content.isEmpty {
            pendingContentDelta.append(contentsOf: tail.content)
            emitCompanion(.speechDelta(tail.content, actionTag: actionTag))
        }
        flushBufferedDeltas()
        activeToolActivity = nil
        isComputerUseExecuting = false
        livePreview.finishSessionKeepingLastFrame()
        if let idx = messages.firstIndex(where: { $0.id == targetID }) {
            messages[idx].isStreaming = false
        }
        streamingMessageID = nil
        phase = .conversing
        emitCompanion(.streamingChanged(false))
        emitCompanion(.assistantFinished)
        emitCompanion(.speechTurnFinished(actionTag: actionTag))

        let finalText = messages.first(where: { $0.id == targetID })?.displayText ?? ""
        if detectTakeover {
            isAwaitingManualTakeover = AntigravityComputerUseProfile.detectManualTakeoverCue(in: finalText)
        }
        emitCompanion(.turnCompleted(TurnCompletionInfo(
            durationSeconds: max(0, Date().timeIntervalSince(startedAt)),
            backend: backend,
            wasSubstantive: actionTag != "translate" && finalText.count >= 24,
            actionTag: actionTag
        )))
        persistCurrentSession()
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
                    emitCompanion(.mood(.curious))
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
            // Coalesce high-frequency SSE tokens (~30Hz) for smooth Markdown layout.
            try? await Task.sleep(for: .milliseconds(33))
            guard let self else { return }
            self.flushTask = nil
            self.flushBufferedDeltas()
        }
    }

    func flushBufferedDeltas() {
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
            emitCompanion(.assistantDelta(chunk))
        }
    }

    func cancelStreamInternal() {
        streamTask?.cancel()
        streamTask = nil
        flushTask?.cancel()
        flushTask = nil
    }
}
