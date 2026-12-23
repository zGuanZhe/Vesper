import Foundation

/// Identifies which local AI agent emitted an inbox lifecycle event.
public enum ExternalAgentSource: String, Sendable, Codable, Equatable {
    case antigravity
    case claudeCode = "claude_code"
    case codex
    case custom

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .custom: return "外部任务"
        }
    }
}

/// Lifecycle phase emitted by an external agent hook (e.g. Antigravity `PreInvocation` / `Stop`).
public enum ExternalAgentEventKind: String, Sendable, Codable, Equatable {
    case turnStarted = "turn_started"
    case turnCompleted = "turn_completed"
    case turnFailed = "turn_failed"
}

/// Versioned JSON payload dropped atomically into `~/Library/Application Support/Vesper/inbox/*.json`
/// by official agent lifecycle hooks (Antigravity `hooks.json`, Claude Code hooks, etc.).
public struct ExternalAgentEvent: Sendable, Codable, Equatable {
    public let id: String
    public let source: ExternalAgentSource
    public let surface: String
    public let kind: ExternalAgentEventKind
    public let conversationId: String?
    public let taskTitle: String?
    public let summary: String?
    public let durationSeconds: Double?
    public let bundleIdentifier: String?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        source: ExternalAgentSource,
        surface: String = "desktop",
        kind: ExternalAgentEventKind,
        conversationId: String? = nil,
        taskTitle: String? = nil,
        summary: String? = nil,
        durationSeconds: Double? = nil,
        bundleIdentifier: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.surface = surface
        self.kind = kind
        self.conversationId = conversationId
        self.taskTitle = taskTitle
        self.summary = summary
        self.durationSeconds = durationSeconds
        self.bundleIdentifier = bundleIdentifier
        self.timestamp = timestamp
    }

    /// Cleans raw user prompt snippets into a compact, whisper-friendly title (<= 18 chars).
    public static func cleanTaskTitle(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        // Strip leading slash commands or XML/bracket tags if present.
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > 18 {
            return String(text.prefix(17)) + "…"
        }
        return text
    }

    public static func decode(from data: Data) -> ExternalAgentEvent? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let event = try? decoder.decode(ExternalAgentEvent.self, from: data) {
            return event
        }
        // Fallback for fractional-second ISO-8601 strings produced by JavaScript Date.toISOString().
        let fallback = JSONDecoder()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        fallback.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            let str = try container.decode(String.self)
            if let date = formatter.date(from: str) {
                return date
            }
            let basic = ISO8601DateFormatter()
            if let date = basic.date(from: str) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return try? fallback.decode(ExternalAgentEvent.self, from: data)
    }
}

/// Decision produced by `AffectiveStateEngine` for an incoming external agent event.
public enum ExternalAgentReaction: Sendable, Equatable {
    case ignore
    case subtleMoodOnly(CompanionMood)
    case deferForTyping(CompanionWhisper)
    case whisper(CompanionWhisper)
}

public extension AffectiveStateEngine {
    /// Evaluates how Hiyori should react to an external agent lifecycle event (such as Antigravity Desktop
    /// completing or failing a turn) while strictly enforcing flow protection and foreground deduplication.
    func evaluateExternalAgentEvent(
        _ event: ExternalAgentEvent,
        frontmostBundleID: String,
        isVesperStreamingCLI: Bool,
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        now: Date = Date()
    ) -> ExternalAgentReaction {
        // Ignore stale inbox events older than 3 minutes.
        if now.timeIntervalSince(event.timestamp) > 180 {
            return .ignore
        }
        // Avoid duplicating Vesper's own embedded `agy` CLI stream notifications.
        if event.source == .antigravity && event.surface == "cli" && isVesperStreamingCLI {
            return .ignore
        }

        switch event.kind {
        case .turnStarted:
            // Quiet attentive glance only when not actively interrupting Vesper chat.
            return context.isChatCardOpen ? .ignore : .subtleMoodOnly(.curious)

        case .turnCompleted, .turnFailed:
            let isFailure = (event.kind == .turnFailed)
            let targetBundle = event.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
            let isUserAlreadyWatchingTarget = (targetBundle != nil && !targetBundle!.isEmpty && targetBundle == frontmostBundleID)

            // Update affective state gently regardless of whisper suppression.
            _ = recordMood(isFailure ? .curious : .star, at: now)

            // If the user is already staring straight at Antigravity Desktop, stay unobtrusive!
            if isUserAlreadyWatchingTarget {
                return .subtleMoodOnly(isFailure ? .curious : .happy)
            }

            guard proactivity != .silent else {
                return .subtleMoodOnly(isFailure ? .curious : .happy)
            }

            // Skip very short trivial turns on `.occasional` (unless it failed).
            if !isFailure, let dur = event.durationSeconds {
                let minDur: Double = (proactivity == .lively) ? 4.0 : 10.0
                if dur < minDur {
                    return .subtleMoodOnly(.happy)
                }
            }

            let sourceName = event.source.displayName
            let titleText = ExternalAgentEvent.cleanTaskTitle(event.taskTitle)
            let message: String
            let mood: CompanionMood
            if isFailure {
                if let titleText {
                    message = "\(sourceName) 那边「\(titleText)」好像卡住停下来了呢……要去看看吗？"
                } else {
                    message = "\(sourceName) 那边的任务好像遇到点小状况停住了呢。"
                }
                mood = .tears
            } else {
                if let titleText {
                    message = "\(sourceName) 那边「\(titleText)」跑完啦，欸嘿～"
                } else {
                    message = "\(sourceName) 那边的任务跑完啦，欸嘿～"
                }
                mood = .star
            }

            let whisper = CompanionWhisper(
                kind: .externalAgentTask,
                message: message,
                mood: mood,
                displayDuration: 6.8,
                followUpHint: titleText.map { "刚才 \(sourceName) 那边的「\($0)」已经跑完啦，我们接着聊？" },
                targetBundleID: targetBundle,
                sourceLabel: sourceName
            )

            // Hard flow guards: fullscreen, DND, or open Vesper chat card stay strictly silent.
            if context.isChatCardOpen || context.isFullscreenAppActive || context.isDoNotDisturbActive {
                return .subtleMoodOnly(isFailure ? .curious : .happy)
            }

            // If user is mid-keystroke, defer briefly until their hands pause instead of dropping a real completion alert!
            if context.isTypingRecently {
                return .deferForTyping(whisper)
            }

            return .whisper(whisper)
        }
    }
}
