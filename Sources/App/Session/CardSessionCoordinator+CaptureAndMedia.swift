import Foundation
import VesperCore

// MARK: - External Selections, OCR, Video Digest, Voice Input & AGY Prewarm

extension CardSessionCoordinator {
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
            emitCompanion(.bargeIn)
            settingsStore.settings.ttsBackend = .off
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

    func receiveOwnWindowSelection(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if messages.isEmpty, let ctxText = context?.trimmedText, trimmed == ctxText {
            return
        }

        if let lastAnswer = messages.last(where: { $0.role == .assistant })?.displayText,
           lastAnswer.contains(trimmed) {
            subSelection = SubSelection(text: trimmed, surroundingText: lastAnswer, origin: .answer)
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

    func clearSubSelection() {
        subSelection = nil
    }

    // MARK: - OCR & Screen Image Attachments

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

    // MARK: - MoonDigest Video Summary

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
}
