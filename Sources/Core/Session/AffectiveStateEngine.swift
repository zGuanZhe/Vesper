import Foundation

/// High-level semantic category of the currently active macOS foreground application.
public enum AmbientAppCategory: String, Sendable, Codable, Equatable {
    case coding
    case reading
    case writing
    case browsing
    case media
    case communication
    case other

    public static func classify(bundleIdentifier: String?, localizedName: String? = nil) -> AmbientAppCategory {
        let id = (bundleIdentifier ?? "").lowercased()
        let name = (localizedName ?? "").lowercased()

        if id.contains("xcode") || id.contains("vscode") || id.contains("cursor")
            || id.contains("jetbrains") || id.contains("ghostty") || id.contains("iterm")
            || id.contains("terminal") || id.contains("warp") || id.contains("zed")
            || id.contains("antigravity") || id.contains("t3code") {
            return .coding
        }
        if id.contains("obsidian") || id.contains("notion") || id.contains("craft")
            || id.contains("bear") || id.contains("ulysses") || id.contains("typora")
            || id.contains("pages") || id.contains("word") {
            return .writing
        }
        if id.contains("preview") || id.contains("ibooks") || id.contains("kindle")
            || id.contains("pdf") || id.contains("reeder") || id.contains("readwise")
            || id.contains("zotero") {
            return .reading
        }
        if id.contains("safari") || id.contains("chrome") || id.contains("arc")
            || id.contains("firefox") || id.contains("brave") || id.contains("edge")
            || id.contains("dia") || id.contains("comet") {
            return .browsing
        }
        if id.contains("music") || id.contains("spotify") || id.contains("iina")
            || id.contains("vlc") || id.contains("bilibili") || id.contains("youtube")
            || id.contains("netflix") || id.contains("tv") || name.contains("player") {
            return .media
        }
        if id.contains("wechat") || id.contains("xinweixin") || id.contains("telegram")
            || id.contains("discord") || id.contains("slack") || id.contains("mail")
            || id.contains("messages") || id.contains("lark") || id.contains("feishu") {
            return .communication
        }
        return .other
    }
}

/// Snapshot of user flow & environment signals used strictly to protect focus before emitting a whisper.
public struct AmbientFlowContext: Sendable, Equatable {
    public let frontmostCategory: AmbientAppCategory
    public let isTypingRecently: Bool
    public let isFullscreenAppActive: Bool
    public let isDoNotDisturbActive: Bool
    public let isChatCardOpen: Bool
    public let idleSeconds: TimeInterval

    public init(
        frontmostCategory: AmbientAppCategory = .other,
        isTypingRecently: Bool = false,
        isFullscreenAppActive: Bool = false,
        isDoNotDisturbActive: Bool = false,
        isChatCardOpen: Bool = false,
        idleSeconds: TimeInterval = 0
    ) {
        self.frontmostCategory = frontmostCategory
        self.isTypingRecently = isTypingRecently
        self.isFullscreenAppActive = isFullscreenAppActive
        self.isDoNotDisturbActive = isDoNotDisturbActive
        self.isChatCardOpen = isChatCardOpen
        self.idleSeconds = idleSeconds
    }

    /// True whenever the user is in deep flow or an interrupt-sensitive context.
    public var isFocusProtected: Bool {
        isChatCardOpen || isTypingRecently || isFullscreenAppActive || isDoNotDisturbActive
    }
}

/// Smoothly decaying continuous affective state representing Hiyori's subtle emotional baseline.
public struct AffectiveSnapshot: Sendable, Codable, Equatable {
    /// Emotional pleasantness in [-1.0, 1.0]. Neutral-warm resting baseline: 0.28.
    public var valence: Double
    /// Gentle wakeful alertness in [0.0, 1.0]. Resting baseline: 0.64.
    public var energy: Double
    /// Sustained companionship warmth in [0.0, 1.0]. Resting baseline: 0.60.
    public var warmth: Double
    public var lastUpdatedAt: Date

    public static let baselineValence = 0.28
    public static let baselineEnergy = 0.64
    public static let baselineWarmth = 0.60

    public init(
        valence: Double = AffectiveSnapshot.baselineValence,
        energy: Double = AffectiveSnapshot.baselineEnergy,
        warmth: Double = AffectiveSnapshot.baselineWarmth,
        lastUpdatedAt: Date = Date()
    ) {
        self.valence = Self.clamp(valence, -1.0, 1.0)
        self.energy = Self.clamp(energy, 0.0, 1.0)
        self.warmth = Self.clamp(warmth, 0.0, 1.0)
        self.lastUpdatedAt = lastUpdatedAt
    }

    public static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }
}

/// Subtle Live2D resting parameter modulation derived from `AffectiveSnapshot`.
public struct AffectiveLive2DBaseline: Sendable, Equatable {
    /// Resting smile curve mapped gently into [0.16, 0.52] (default ~0.34).
    public let baseMouthForm: Double
    /// Gentle eye liveliness factor in [0.92, 1.00] (never forces drowsy half-lids while active).
    public let eyeLiveliness: Double

    public init(baseMouthForm: Double, eyeLiveliness: Double) {
        self.baseMouthForm = baseMouthForm
        self.eyeLiveliness = eyeLiveliness
    }
}

/// Kind of restrained proactive whisper trigger.
public enum WhisperTriggerKind: String, Sendable, Equatable {
    case wakeGreeting
    case longTaskCompleted
    case externalAgentTask
    case memoryRevisit
    case manualPreview
}

/// A restrained whisper payload rendered in the non-activating glass bubble above Hiyori.
public struct CompanionWhisper: Sendable, Equatable {
    public let kind: WhisperTriggerKind
    public let message: String
    public let mood: CompanionMood
    public let displayDuration: TimeInterval
    /// Optional suggested prompt pre-filled or used when the user clicks the whisper to continue chatting.
    public let followUpHint: String?
    /// Optional macOS app bundle ID to bring forward when clicking the whisper (e.g. `com.google.antigravity`).
    public let targetBundleID: String?
    /// Optional compact source badge label shown subtly inside the whisper (e.g. `"Antigravity"`).
    public let sourceLabel: String?
    /// Optional concise task/topic snippet displayed in the eyebrow strip instead of jammed into prose.
    public let topicLabel: String?
    /// Optional compact duration badge (e.g. `"1m 05s"`).
    public let durationLabel: String?

    public init(
        kind: WhisperTriggerKind,
        message: String,
        mood: CompanionMood,
        displayDuration: TimeInterval = 6.0,
        followUpHint: String? = nil,
        targetBundleID: String? = nil,
        sourceLabel: String? = nil,
        topicLabel: String? = nil,
        durationLabel: String? = nil
    ) {
        self.kind = kind
        self.message = message
        self.mood = mood
        self.displayDuration = displayDuration
        self.followUpHint = followUpHint
        self.targetBundleID = targetBundleID
        self.sourceLabel = sourceLabel
        self.topicLabel = topicLabel
        self.durationLabel = durationLabel
    }
}

/// Lightweight, smoothly decaying affective state machine & restrained whisper gate.
/// Designed to stay pure, deterministic, and completely independent of UI frameworks.
public final class AffectiveStateEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let persistenceURL: URL?
    private var state: AffectiveSnapshot
    public let persistedLastUpdatedAt: Date?
    private var lastWhisperAt: Date?
    private var lastMemoryRevisitAt: Date?
    private var lastPickedIndices: [String: Int] = [:]

    public init(
        initialState: AffectiveSnapshot? = nil,
        persistenceURL: URL? = nil
    ) {
        self.persistenceURL = persistenceURL
        if let initialState {
            self.state = initialState
            self.persistedLastUpdatedAt = initialState.lastUpdatedAt
        } else if let persistenceURL, let loaded = Self.load(from: persistenceURL) {
            self.state = loaded
            self.persistedLastUpdatedAt = loaded.lastUpdatedAt
        } else {
            self.state = AffectiveSnapshot()
            self.persistedLastUpdatedAt = nil
        }
    }

    public static var defaultPersistenceURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Vesper/affective_state.json")
    }

    /// Returns the decayed current affective snapshot at `now`.
    public func snapshot(at now: Date = Date()) -> AffectiveSnapshot {
        lock.lock()
        defer { lock.unlock() }
        applyDecayLocked(to: now)
        return state
    }

    /// Translates the current decayed state into gentle Live2D resting mouth & eye liveliness values.
    public func live2DBaseline(at now: Date = Date()) -> AffectiveLive2DBaseline {
        let s = snapshot(at: now)
        // Map valence [-1, 1] + warmth [0, 1] smoothly into resting mouth form [0.16, 0.52].
        let rawMouth = 0.28 + s.valence * 0.14 + (s.warmth - 0.50) * 0.10
        let mouth = AffectiveSnapshot.clamp(rawMouth, 0.16, 0.52)
        // Keep active eyes bright & awake [0.92, 1.00]; low energy only softens marginally.
        let eye = AffectiveSnapshot.clamp(0.92 + s.energy * 0.08, 0.92, 1.00)
        return AffectiveLive2DBaseline(baseMouthForm: mouth, eyeLiveliness: eye)
    }

    /// Applies an emotional impulse from a conversation mood and returns the updated snapshot.
    @discardableResult
    public func recordMood(_ mood: CompanionMood, at now: Date = Date()) -> AffectiveSnapshot {
        lock.lock()
        defer { lock.unlock() }
        applyDecayLocked(to: now)

        switch mood {
        case .gentle:
            state.valence += (AffectiveSnapshot.baselineValence - state.valence) * 0.12
        case .happy:
            state.valence += 0.22
            state.energy += 0.12
            state.warmth += 0.10
        case .star:
            state.valence += 0.26
            state.energy += 0.18
            state.warmth += 0.10
        case .blush:
            state.valence += 0.16
            state.energy += 0.06
            state.warmth += 0.14
        case .pout:
            state.valence -= 0.14
            state.energy += 0.08
            state.warmth += 0.06
        case .curious:
            state.energy += 0.09
            state.warmth += 0.03
        case .shadow:
            state.valence -= 0.10
            state.energy += 0.08
        case .tears:
            state.valence -= 0.18
            state.energy -= 0.06
            state.warmth += 0.12
        case .sleepy:
            state.energy -= 0.24
        }

        clampStateLocked(at: now)
        persistLocked()
        return state
    }

    /// Records a completed dialogue turn to gently nourish companionship warmth.
    @discardableResult
    public func recordConversationTurn(wasSubstantive: Bool, at now: Date = Date()) -> AffectiveSnapshot {
        lock.lock()
        defer { lock.unlock() }
        applyDecayLocked(to: now)

        state.warmth += wasSubstantive ? 0.09 : 0.03
        state.valence += wasSubstantive ? 0.06 : 0.02
        state.energy += 0.04
        clampStateLocked(at: now)
        persistLocked()
        return state
    }

    /// Evaluates whether a proactive whisper is allowed under strict flow protection & cooldowns.
    public func canEmitWhisper(
        kind: WhisperTriggerKind,
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        now: Date = Date()
    ) -> Bool {
        if kind == .manualPreview {
            return true
        }
        guard proactivity != .silent else { return false }
        guard !context.isFocusProtected else { return false }

        lock.lock()
        defer { lock.unlock() }

        if let lastWhisperAt {
            let elapsed = now.timeIntervalSince(lastWhisperAt)
            let minCooldown: TimeInterval
            switch (kind, proactivity) {
            case (.longTaskCompleted, .occasional): minCooldown = 30
            case (.longTaskCompleted, .lively): minCooldown = 15
            case (.wakeGreeting, .occasional): minCooldown = 900
            case (.wakeGreeting, .lively): minCooldown = 420
            case (.memoryRevisit, .occasional): minCooldown = 1800
            case (.memoryRevisit, .lively): minCooldown = 600
            default: minCooldown = 1200
            }
            if elapsed < minCooldown {
                return false
            }
        }
        return true
    }

    /// Attempts to produce a wake-from-sleep / return greeting whisper after genuine absence.
    public func evaluateWakeGreeting(
        awaySeconds: TimeInterval,
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        userName: String = "观",
        now: Date = Date()
    ) -> CompanionWhisper? {
        let minAway: TimeInterval = (proactivity == .lively) ? 480 : 1200
        guard awaySeconds >= minAway else { return nil }
        guard canEmitWhisper(kind: .wakeGreeting, context: context, proactivity: proactivity, now: now) else {
            return nil
        }

        lock.lock()
        lastWhisperAt = now
        applyDecayLocked(to: now)
        state.energy = max(state.energy, 0.66)
        state.warmth += 0.05
        clampStateLocked(at: now)
        persistLocked()
        lock.unlock()

        let msg = awaySeconds >= 3600
            ? pickLine(key: "wake.long", candidates: Self.longAbsenceGreetings(userName: userName))
            : pickLine(key: "wake.short", candidates: Self.shortAbsenceGreetings(userName: userName))
        return CompanionWhisper(
            kind: .wakeGreeting,
            message: msg,
            mood: .happy,
            displayDuration: 6.2,
            sourceLabel: "Hiyori"
        )
    }

    /// Attempts a gentle startup greeting when Vesper cold-starts after genuine absence
    /// (for example at macOS login) without spamming rapid dev rebuild restarts.
    public func evaluateStartupGreeting(
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        userName: String = "观",
        now: Date = Date()
    ) -> CompanionWhisper? {
        guard proactivity != .silent else { return nil }
        guard !context.isChatCardOpen, !context.isFullscreenAppActive, !context.isDoNotDisturbActive else {
            return nil
        }
        guard let lastSeen = persistedLastUpdatedAt else { return nil }
        let awaySeconds = now.timeIntervalSince(lastSeen)
        let minAway: TimeInterval = (proactivity == .lively) ? 480 : 1200
        guard awaySeconds >= minAway else { return nil }

        lock.lock()
        lastWhisperAt = now
        applyDecayLocked(to: now)
        state.energy = max(state.energy, 0.66)
        state.warmth += 0.05
        clampStateLocked(at: now)
        persistLocked()
        lock.unlock()

        let msg = awaySeconds >= 3600
            ? pickLine(key: "wake.long", candidates: Self.longAbsenceGreetings(userName: userName))
            : pickLine(key: "wake.short", candidates: Self.shortAbsenceGreetings(userName: userName))
        return CompanionWhisper(
            kind: .wakeGreeting,
            message: msg,
            mood: .happy,
            displayDuration: 6.2,
            sourceLabel: "Hiyori"
        )
    }

    /// Attempts to produce a gentle completion whisper when a long-running task finishes.
    public func evaluateLongTaskCompletion(
        durationSeconds: TimeInterval,
        backend: ChatBackendKind,
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        now: Date = Date()
    ) -> CompanionWhisper? {
        let minDuration: TimeInterval = (proactivity == .lively) ? 12 : 18
        guard durationSeconds >= minDuration else { return nil }
        guard canEmitWhisper(kind: .longTaskCompleted, context: context, proactivity: proactivity, now: now) else {
            return nil
        }

        lock.lock()
        lastWhisperAt = now
        applyDecayLocked(to: now)
        state.valence += 0.10
        state.warmth += 0.05
        clampStateLocked(at: now)
        persistLocked()
        lock.unlock()

        let source = backend == .antigravity ? "Antigravity" : "Vesper"
        let candidates = [
            "嗯，我写好了喔。",
            "呜姆……理顺了，看看这样顺不顺眼。",
            "好了呢，觉得哪里还差一点再告诉我。",
            "整理好了喔，留给你慢慢看。",
            "欸嘿～这一段我想得挺认真的呢。"
        ]
        return CompanionWhisper(
            kind: .longTaskCompleted,
            message: pickLine(key: "longTask", candidates: candidates),
            mood: .star,
            displayDuration: 6.5,
            sourceLabel: source,
            durationLabel: Self.formatCompactDuration(durationSeconds)
        )
    }

    /// Attempts a restrained revisit of a recent shared journal topic when the user pauses cleanly.
    public func evaluateMemoryRevisit(
        soulSnapshot: AgySoulSnapshot?,
        context: AmbientFlowContext,
        proactivity: CompanionProactivity,
        now: Date = Date()
    ) -> CompanionWhisper? {
        guard canEmitWhisper(kind: .memoryRevisit, context: context, proactivity: proactivity, now: now) else {
            return nil
        }
        // Only gently surface during light pauses (never interrupt active media playback or messaging).
        guard context.frontmostCategory == .reading
            || context.frontmostCategory == .browsing
            || context.frontmostCategory == .writing
            || context.frontmostCategory == .coding
            || context.frontmostCategory == .other else {
            return nil
        }
        // Require a gentle natural pause (idle 30s..300s) so we never interrupt active typing.
        guard context.idleSeconds >= 30 && context.idleSeconds <= 300 else {
            return nil
        }
        guard let topic = Self.extractRecentMemoryTopic(from: soulSnapshot) else {
            return nil
        }

        lock.lock()
        if let lastMemoryRevisitAt, now.timeIntervalSince(lastMemoryRevisitAt) < (proactivity == .lively ? 900 : 2700) {
            lock.unlock()
            return nil
        }
        lastMemoryRevisitAt = now
        lastWhisperAt = now
        lock.unlock()

        let candidates = [
            "呜姆……刚才想起了这件事，后来怎么样了？",
            "呐，以前记下来的这一件……后来顺手弄好了吗？",
            "这个啊，突然又想起来了呢。",
            "不着急的话，有空再接着和我说吧。",
            "前阵子留在这里的这件事，还没忘呢。"
        ]
        return CompanionWhisper(
            kind: .memoryRevisit,
            message: pickLine(key: "memoryRevisit", candidates: candidates),
            mood: .curious,
            displayDuration: 6.8,
            followUpHint: "之前记下的「\(topic)」，我们接着聊聊吧。",
            sourceLabel: "手账",
            topicLabel: topic
        )
    }

    /// Builds a varied natural preview whisper so repeated previews never feel mechanical.
    public func makePreviewWhisper(topic: String?) -> CompanionWhisper {
        let message: String
        let topicLabel: String?
        if let topic, Bool.random() {
            let withTopic = [
                "呐，之前记下来的这一件……要不要接着聊？",
                "这个啊，突然又想起来了呢。"
            ]
            message = pickLine(key: "preview.topic", candidates: withTopic)
            topicLabel = topic
        } else {
            let general = [
                "呐，这样能清楚看见我吗？",
                "嗯……位置刚刚好呢，不吵到你就够了。",
                "在呢，有什么想让我一起看的吗？",
                "欸嘿～突然叫我一下，我会有点开心喔。",
                "不用刻意管我呀，需要的时候喊我就好。",
                "嘿嘿～你一直在试这个的话，我也会当成你在找我喔。"
            ]
            message = pickLine(key: "preview.general", candidates: general)
            topicLabel = nil
        }
        return CompanionWhisper(
            kind: .manualPreview,
            message: message,
            mood: .gentle,
            displayDuration: 6.2,
            sourceLabel: "Hiyori",
            topicLabel: topicLabel
        )
    }

    /// Picks a candidate line while strictly avoiding repeating the immediately preceding line for `key`.
    public func pickLine(key: String, candidates: [String]) -> String {
        guard !candidates.isEmpty else { return "" }
        guard candidates.count > 1 else { return candidates[0] }
        lock.lock()
        let prev = lastPickedIndices[key]
        var idx = Int.random(in: 0..<candidates.count)
        if let prev, idx == prev {
            idx = (idx + 1 + Int.random(in: 0..<(candidates.count - 1))) % candidates.count
        }
        lastPickedIndices[key] = idx
        lock.unlock()
        return candidates[idx]
    }

    public static func formatCompactDuration(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= 1 else { return nil }
        let total = Int(round(seconds))
        if total < 60 {
            return "\(total)s"
        }
        let mins = total / 60
        let secs = total % 60
        return secs == 0 ? "\(mins)m" : "\(mins)m \(secs)s"
    }

    private static func longAbsenceGreetings(userName: String) -> [String] {
        [
            "欢迎回来，\(userName)～",
            "欢迎回来，\(userName)……这边一直很安静呢。",
            "你回来啰，\(userName)。慢慢来就好。",
            "啊，欢迎回来，\(userName)。今天也一起看看？",
            "欢迎回来，\(userName)……总算又听见你这边的动静了。"
        ]
    }

    private static func shortAbsenceGreetings(userName: String) -> [String] {
        [
            "回来啦，\(userName)～",
            "欢迎回来，感觉轻松一点了吗？",
            "慢慢来就好喔，不用急。",
            "嗯……我还是在原地等你呢。",
            "歇了一会儿，现在好些了吗？"
        ]
    }

    /// Extracts a compact, natural topic phrase (<= 18 chars) from the latest agy-soul journal entry.
    public static func extractRecentMemoryTopic(from snapshot: AgySoulSnapshot?) -> String? {
        guard let snapshot else { return nil }
        for entry in snapshot.recentJournals {
            // Strip leading date stamps like "[2026-12-23]" or "2026-12-23:" and bullet noise.
            var cleaned = entry
                .replacingOccurrences(of: #"^\s*\[?\d{4}[-/]\d{1,2}[-/]\d{1,2}[^\]]*\]?[:：\s-]*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty { continue }
            // Take the first short clause before punctuation.
            let separators = CharacterSet(charactersIn: "。！？；\n")
            if let range = cleaned.rangeOfCharacter(from: separators) {
                cleaned = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if cleaned.count >= 4 {
                if cleaned.count > 18 {
                    cleaned = String(cleaned.prefix(17)) + "…"
                }
                return cleaned
            }
        }
        return nil
    }

    // MARK: - Internal Helpers

    private func applyDecayLocked(to now: Date) {
        let dt = max(0, now.timeIntervalSince(state.lastUpdatedAt))
        guard dt > 0.5 else { return }

        // Smooth exponential decay toward resting baseline.
        let valenceFactor = exp(-dt / (25.0 * 60.0))
        let energyFactor = exp(-dt / (20.0 * 60.0))
        let warmthFactor = exp(-dt / (6.0 * 3600.0))

        state.valence = AffectiveSnapshot.baselineValence + (state.valence - AffectiveSnapshot.baselineValence) * valenceFactor
        state.energy = AffectiveSnapshot.baselineEnergy + (state.energy - AffectiveSnapshot.baselineEnergy) * energyFactor
        state.warmth = AffectiveSnapshot.baselineWarmth + (state.warmth - AffectiveSnapshot.baselineWarmth) * warmthFactor
        state.lastUpdatedAt = now
    }

    private func clampStateLocked(at now: Date) {
        state.valence = AffectiveSnapshot.clamp(state.valence, -1.0, 1.0)
        state.energy = AffectiveSnapshot.clamp(state.energy, 0.0, 1.0)
        state.warmth = AffectiveSnapshot.clamp(state.warmth, 0.0, 1.0)
        state.lastUpdatedAt = now
    }

    private func persistLocked() {
        guard let persistenceURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: persistenceURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: persistenceURL, options: .atomic)
        } catch {
            // Non-fatal persistence error; keep running cleanly in memory.
        }
    }

    private static func load(from url: URL) -> AffectiveSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AffectiveSnapshot.self, from: data)
    }
}
