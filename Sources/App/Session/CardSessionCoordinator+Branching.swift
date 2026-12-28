import Foundation
import VesperCore

// MARK: - Side-by-Side Branching & Sub-Selection Forking

extension CardSessionCoordinator {
    func sendBranchFromComposer() {
        let question = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = subSelection
        let manualImage = pendingImage
        let shouldAutoCapture = manualImage == nil && isAutoScreenCaptureEnabled && !question.isEmpty
        guard !question.isEmpty || quote != nil || manualImage != nil else { return }

        let inheritedHistory = fullHistorySnapshotForBranch()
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

        // Leave parent conversation untouched; clear only transient input state.
        composerText = ""
        subSelection = nil
        pendingImage = nil

        if shouldAutoCapture, let captureHandler = onRequestCaptureScreenForSend {
            let inheritedContext = context
            let metadata = makeBranchMetadata(anchor: anchor, inheritedHistory: inheritedHistory)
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
                self.emitWindow(.spawnBranch(request))
            }
            return
        }

        let request = makeBranchRequest(
            anchor: anchor,
            inheritedHistory: inheritedHistory,
            displayText: displayText,
            promptText: promptText,
            actionTag: actionTag,
            attachedQuote: attachedQuote,
            attachedImage: manualImage
        )
        emitWindow(.spawnBranch(request))
    }

    func branchTranslateSubSelection() {
        guard let quote = subSelection else { return }
        let prompt = PromptTemplates.translatePrompt(
            text: quote.text,
            preferredLanguage: settingsStore.settings.preferredTranslationLanguage,
            surrounding: quote.surroundingText
        )
        subSelection = nil
        emitWindow(.spawnBranch(makeBranchRequest(
            anchor: quote.text,
            inheritedHistory: fullHistorySnapshotForBranch(),
            displayText: "翻译",
            promptText: prompt,
            actionTag: "translate",
            attachedQuote: quote.text
        )))
    }

    func branchExplainSubSelection() {
        guard let quote = subSelection else { return }
        let prompt = PromptTemplates.explainPrompt(text: quote.text, surrounding: quote.surroundingText)
        subSelection = nil
        emitWindow(.spawnBranch(makeBranchRequest(
            anchor: quote.text,
            inheritedHistory: fullHistorySnapshotForBranch(),
            displayText: "解释",
            promptText: prompt,
            actionTag: "explain",
            attachedQuote: quote.text
        )))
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

    private func makeBranchMetadata(anchor: String?, inheritedHistory: [ConversationMessage]) -> BranchMetadata {
        BranchMetadata(
            parentSessionID: sessionID,
            depth: (branchMetadata?.depth ?? 0) + 1,
            anchorLabel: anchor,
            inheritedMessages: inheritedHistory
        )
    }

    private func makeBranchRequest(
        anchor: String?,
        inheritedHistory: [ConversationMessage],
        displayText: String,
        promptText: String,
        actionTag: String?,
        attachedQuote: String?,
        attachedImage: ImageAttachment? = nil
    ) -> BranchLaunchRequest {
        BranchLaunchRequest(
            metadata: makeBranchMetadata(anchor: anchor, inheritedHistory: inheritedHistory),
            inheritedContext: context,
            displayText: displayText,
            promptText: promptText,
            actionTag: actionTag,
            attachedQuote: attachedQuote,
            attachedImage: attachedImage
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
}
