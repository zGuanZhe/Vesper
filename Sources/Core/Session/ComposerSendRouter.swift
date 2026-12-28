import Foundation

/// Inputs required to decide how a composer submission should be routed without UI or side effects.
public struct ComposerSubmissionInput: Sendable {
    public let rawText: String
    public let hasManualImage: Bool
    public let isAutoScreenCaptureEnabled: Bool
    public let hasExistingMessages: Bool
    public let hasInheritedMessages: Bool
    public let contextText: String?
    public let subSelectionText: String?
    public let activeVideoURL: String?

    public init(
        rawText: String,
        hasManualImage: Bool,
        isAutoScreenCaptureEnabled: Bool,
        hasExistingMessages: Bool,
        hasInheritedMessages: Bool,
        contextText: String?,
        subSelectionText: String?,
        activeVideoURL: String?
    ) {
        self.rawText = rawText
        self.hasManualImage = hasManualImage
        self.isAutoScreenCaptureEnabled = isAutoScreenCaptureEnabled
        self.hasExistingMessages = hasExistingMessages
        self.hasInheritedMessages = hasInheritedMessages
        self.contextText = contextText
        self.subSelectionText = subSelectionText
        self.activeVideoURL = activeVideoURL
    }
}

/// Deterministic execution plan returned by `ComposerSendRouter.plan(_:)`.
public enum ComposerSubmissionPlan: Sendable, Equatable {
    case noop
    case summarizeVideo
    case fetchVideoFrameAndAsk(
        videoURL: String,
        frameSeconds: Int,
        displayText: String,
        promptText: String,
        attachedQuote: String?
    )
    case sendTurn(
        displayText: String,
        promptText: String,
        actionTag: String?,
        attachedQuote: String?,
        promoteToAntigravity: Bool,
        requiresAutoScreenCapture: Bool,
        detectedVideoURL: String?
    )
}

/// Pure routing engine for composer submissions: `/do` Computer Use shortcuts, video links,
/// timestamped video frame lookup, MoonDigest pasted transcripts, and default screen prompts.
public enum ComposerSendRouter {
    public static let defaultScreenQuestion = "请看看当前屏幕画面，帮我简要说明或回答。"

    public static func plan(_ input: ComposerSubmissionInput) -> ComposerSubmissionPlan {
        let rawTyped = input.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldAutoCapture = !input.hasManualImage && input.isAutoScreenCaptureEnabled
        guard !rawTyped.isEmpty || input.hasManualImage || shouldAutoCapture else {
            return .noop
        }

        // `/do <task>` switches to AGY Computer Use from any mode.
        var typed = rawTyped
        var forcedActionTag: String? = nil
        var promoteToAntigravity = false
        let lowered = typed.lowercased()
        if lowered.hasPrefix("/do ") || lowered == "/do" {
            let stripped = String(typed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty else { return .noop }
            typed = stripped
            forcedActionTag = "computer_use"
            promoteToAntigravity = true
        }

        let question = typed.isEmpty ? defaultScreenQuestion : typed
        let quote = input.subSelectionText
        let includeContext = (!input.hasExistingMessages && !input.hasInheritedMessages) ? input.contextText : nil

        // Bare Bilibili/YouTube link (or short prompt containing one) on a fresh chat routes through MoonDigest.
        if !promoteToAntigravity,
           !input.hasManualImage,
           !shouldAutoCapture,
           !input.hasExistingMessages,
           VideoDigestHelper.extractVideoURL(from: typed) != nil,
           typed.count <= 260 {
            return .summarizeVideo
        }

        // Visual timestamp inquiry ("看看 05:20 的画面") while discussing an active video fetches that exact frame.
        if !promoteToAntigravity,
           !input.hasManualImage,
           !shouldAutoCapture,
           let videoURL = input.activeVideoURL ?? VideoDigestHelper.extractVideoURL(from: input.contextText ?? "")?.url,
           let frameSeconds = VideoDigestHelper.extractFrameTimestampSeconds(from: question) {
            let prompt = PromptTemplates.questionPrompt(
                question: question,
                context: includeContext,
                attachedQuote: quote
            )
            return .fetchVideoFrameAndAsk(
                videoURL: videoURL,
                frameSeconds: frameSeconds,
                displayText: question,
                promptText: prompt,
                attachedQuote: quote
            )
        }

        let prompt: String
        var detectedVideoURL: String? = nil
        if let includeContext,
           let detected = VideoDigestHelper.detectMoonDigestTranscript(in: includeContext) {
            detectedVideoURL = detected.url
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

        return .sendTurn(
            displayText: question,
            promptText: prompt,
            actionTag: forcedActionTag,
            attachedQuote: quote,
            promoteToAntigravity: promoteToAntigravity,
            requiresAutoScreenCapture: shouldAutoCapture,
            detectedVideoURL: detectedVideoURL
        )
    }
}
