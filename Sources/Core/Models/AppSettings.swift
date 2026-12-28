import Foundation

public enum AppearanceMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum CompanionAnchorMode: String, CaseIterable, Sendable, Codable, Identifiable {
    case aboveCompanion
    case nearCursor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aboveCompanion: return "角色头顶"
        case .nearCursor: return "跟随鼠标"
        }
    }
}

public enum CompanionProactivity: String, CaseIterable, Sendable, Codable, Identifiable {
    case silent
    case occasional
    case lively

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .silent: return "静默守候"
        case .occasional: return "偶尔轻语"
        case .lively: return "灵动伴读"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .silent: return "只流转细腻神态，绝不主动弹出轻语气泡"
        case .occasional: return "仅在久别唤醒、长任务完成或偶尔记忆回访时轻声气泡提醒（推荐）"
        case .lively: return "冷却更短，更常在你切回阅读/歇气间隙轻语陪伴"
        }
    }
}

public enum CompanionAccessory: String, CaseIterable, Sendable, Codable, Identifiable {
    case none
    case santaHat

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "无配饰"
        case .santaHat: return "圣诞帽"
        }
    }
}

public enum CompanionOutfit: String, CaseIterable, Sendable, Codable, Identifiable {
    case lavenderPajama
    case cozyTurtleneck
    case sailorUniform
    case laceBlouse
    case cozyHoodie
    case winterCape

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lavenderPajama: return "真丝睡衣"
        case .cozyTurtleneck: return "高领毛衣"
        case .sailorUniform: return "学院水手服"
        case .laceBlouse: return "书房蕾丝装"
        case .cozyHoodie: return "连帽卫衣"
        case .winterCape: return "毛领冬日装"
        }
    }
}

public enum MusicRhythmSource: String, CaseIterable, Sendable, Codable, Identifiable {
    case echoMusic
    case systemAudio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .echoMusic: return "EchoMusic（默认）"
        case .systemAudio: return "全系统音频"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .echoMusic: return "仅监听 EchoMusic 的播放音频，看网课、开会或播报语音时不会误摇头"
        case .systemAudio: return "监听全系统音频输出（自动排除 Vesper 自身语音），支持网页和任意播放器"
        }
    }
}

public enum TTSBackendKind: String, CaseIterable, Sendable, Codable, Identifiable {
    case off
    case edgeTTS
    case openAISpeech
    case systemVoice

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "静音"
        case .edgeTTS: return "Edge 轻声"
        case .openAISpeech: return "OpenAI / MLX"
        case .systemVoice: return "系统离线"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .off: return "关闭语音播报，仅保留流畅文本口型动画"
        case .edgeTTS: return "零本地内存 · 免费微软神经语音（推荐 zh-CN-XiaoyiNeural / XiaoxiaoNeural）"
        case .openAISpeech: return "兼容 /v1/audio/speech，可直连本地 Qwen3-TTS (mlx-audio) 克隆音色或云端 TTS"
        case .systemVoice: return "纯离线 macOS 原生语音兜底（Tingting / Meijia / Kyoko）"
        }
    }
}

public struct AppSettings: Sendable, Codable, Equatable {
    public var baseURL: String
    public var defaultModel: String
    public var visionModelOverride: String
    public var systemPromptOverride: String
    public var preferredTranslationLanguage: String
    public var pinnedByDefault: Bool
    public var appearance: AppearanceMode
    public var autoCaptureSelectionWhileOpen: Bool
    public var restoreLastSessionOnReopen: Bool
    public var saveFastModeSessions: Bool
    public var launchAtLogin: Bool
    public var streamTimeoutSeconds: Double
    public var companionEnabled: Bool
    public var companionAnchorMode: CompanionAnchorMode
    public var companionScale: Double
    public var companionVerticalOffset: Double
    public var companionHeadFollowStrength: Double
    public var companionPersonaEnabled: Bool
    public var companionPositionX: Double?
    public var companionPositionY: Double?
    public var companionModelDirectory: String
    public var autoAttachScreenOnSend: Bool
    public var chatBackend: ChatBackendKind
    public var antigravityBinaryPath: String
    public var antigravityModel: String
    public var antigravityCUModel: String
    public var antigravityMode: String
    public var antigravityWorkingDirectory: String
    public var antigravityUseLeanCUAgent: Bool
    public var antigravityAutoApproveCU: Bool
    public var syncAgySoulCard: Bool
    public var companionMemoryEnabled: Bool
    public var companionProactivity: CompanionProactivity
    public var obsidianArchiveDirectory: String
    public var ttsBackend: TTSBackendKind
    public var ttsVoice: String
    public var ttsSpeechBaseURL: String
    public var ttsSpeechModel: String
    public var ttsSpeechRate: Double
    public var companionAccessory: CompanionAccessory
    public var companionOutfit: CompanionOutfit
    public var musicRhythmEnabled: Bool
    public var musicRhythmSource: MusicRhythmSource
    public var musicRhythmIntensity: Double
    public var moonDigestObsidianDirectory: String
    public var canvasAutoClearOnExit: Bool
    public var canvasDefaultLaserFade: Bool
    public var canvasFollowScrollByDefault: Bool
    public var canvasDefaultPenWidth: Double
    public var canvasSnapshotDirectory: String

    public static let defaultBaseURL = "http://127.0.0.1:3000/v1"
    public static let defaultModelID = "deepseek-v4.1-flash"
    public static let defaultAntigravityBinary = "/opt/homebrew/bin/agy"
    public static let defaultAntigravityModel = "Gemini Helium (Low)"
    public static let defaultAntigravityCUModel = "Gemini Helium (Low)"
    public static let defaultObsidianArchiveDirectory = "~/Obsidian/Note/AIcowork/Vesper归档"
    public static let defaultMoonDigestObsidianDirectory = "~/Obsidian/Note/MoonDigest"
    public static let defaultTTSVoice = "zh-CN-XiaoyiNeural"
    public static let defaultTTSSpeechModel = "tts-1"

    public init(
        baseURL: String = AppSettings.defaultBaseURL,
        defaultModel: String = AppSettings.defaultModelID,
        visionModelOverride: String = "",
        systemPromptOverride: String = "",
        preferredTranslationLanguage: String = "简体中文",
        pinnedByDefault: Bool = false,
        appearance: AppearanceMode = .system,
        autoCaptureSelectionWhileOpen: Bool = true,
        restoreLastSessionOnReopen: Bool = true,
        saveFastModeSessions: Bool = false,
        launchAtLogin: Bool = false,
        streamTimeoutSeconds: Double = 60,
        companionEnabled: Bool = true,
        companionAnchorMode: CompanionAnchorMode = .aboveCompanion,
        companionScale: Double = 1.0,
        companionVerticalOffset: Double = 0.14,
        companionHeadFollowStrength: Double = 0.65,
        companionPersonaEnabled: Bool = true,
        companionPositionX: Double? = nil,
        companionPositionY: Double? = nil,
        companionModelDirectory: String = "",
        autoAttachScreenOnSend: Bool = false,
        chatBackend: ChatBackendKind = .openAICompatible,
        antigravityBinaryPath: String = AppSettings.defaultAntigravityBinary,
        antigravityModel: String = AppSettings.defaultAntigravityModel,
        antigravityCUModel: String = AppSettings.defaultAntigravityCUModel,
        antigravityMode: String = "auto",
        antigravityWorkingDirectory: String = "",
        antigravityUseLeanCUAgent: Bool = true,
        antigravityAutoApproveCU: Bool = true,
        syncAgySoulCard: Bool = true,
        companionMemoryEnabled: Bool = true,
        companionProactivity: CompanionProactivity = .occasional,
        obsidianArchiveDirectory: String = AppSettings.defaultObsidianArchiveDirectory,
        ttsBackend: TTSBackendKind = .edgeTTS,
        ttsVoice: String = AppSettings.defaultTTSVoice,
        ttsSpeechBaseURL: String = "",
        ttsSpeechModel: String = AppSettings.defaultTTSSpeechModel,
        ttsSpeechRate: Double = 1.0,
        companionAccessory: CompanionAccessory = .santaHat,
        companionOutfit: CompanionOutfit = .lavenderPajama,
        musicRhythmEnabled: Bool = true,
        musicRhythmSource: MusicRhythmSource = .echoMusic,
        musicRhythmIntensity: Double = 1.0,
        moonDigestObsidianDirectory: String = AppSettings.defaultMoonDigestObsidianDirectory,
        canvasAutoClearOnExit: Bool = true,
        canvasDefaultLaserFade: Bool = false,
        canvasFollowScrollByDefault: Bool = true,
        canvasDefaultPenWidth: Double = 3.6,
        canvasSnapshotDirectory: String = ""
    ) {
        self.baseURL = baseURL
        self.defaultModel = defaultModel
        self.visionModelOverride = visionModelOverride
        self.systemPromptOverride = systemPromptOverride
        self.preferredTranslationLanguage = preferredTranslationLanguage
        self.pinnedByDefault = pinnedByDefault
        self.appearance = appearance
        self.autoCaptureSelectionWhileOpen = autoCaptureSelectionWhileOpen
        self.restoreLastSessionOnReopen = restoreLastSessionOnReopen
        self.saveFastModeSessions = saveFastModeSessions
        self.launchAtLogin = launchAtLogin
        self.streamTimeoutSeconds = streamTimeoutSeconds
        self.companionEnabled = companionEnabled
        self.companionAnchorMode = companionAnchorMode
        self.companionScale = companionScale
        self.companionVerticalOffset = companionVerticalOffset
        self.companionHeadFollowStrength = companionHeadFollowStrength
        self.companionPersonaEnabled = companionPersonaEnabled
        self.companionPositionX = companionPositionX
        self.companionPositionY = companionPositionY
        self.companionModelDirectory = companionModelDirectory
        self.autoAttachScreenOnSend = autoAttachScreenOnSend
        self.chatBackend = chatBackend
        self.antigravityBinaryPath = antigravityBinaryPath
        self.antigravityModel = antigravityModel
        self.antigravityCUModel = antigravityCUModel
        self.antigravityMode = antigravityMode
        self.antigravityWorkingDirectory = antigravityWorkingDirectory
        self.antigravityUseLeanCUAgent = antigravityUseLeanCUAgent
        self.antigravityAutoApproveCU = antigravityAutoApproveCU
        self.syncAgySoulCard = syncAgySoulCard
        self.companionMemoryEnabled = companionMemoryEnabled
        self.companionProactivity = companionProactivity
        self.obsidianArchiveDirectory = obsidianArchiveDirectory
        self.ttsBackend = ttsBackend
        self.ttsVoice = ttsVoice
        self.ttsSpeechBaseURL = ttsSpeechBaseURL
        self.ttsSpeechModel = ttsSpeechModel
        self.ttsSpeechRate = ttsSpeechRate
        self.companionAccessory = companionAccessory
        self.companionOutfit = companionOutfit
        self.musicRhythmEnabled = musicRhythmEnabled
        self.musicRhythmSource = musicRhythmSource
        self.musicRhythmIntensity = musicRhythmIntensity
        self.moonDigestObsidianDirectory = moonDigestObsidianDirectory
        self.canvasAutoClearOnExit = canvasAutoClearOnExit
        self.canvasDefaultLaserFade = canvasDefaultLaserFade
        self.canvasFollowScrollByDefault = canvasFollowScrollByDefault
        self.canvasDefaultPenWidth = canvasDefaultPenWidth
        self.canvasSnapshotDirectory = canvasSnapshotDirectory
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? Self.defaultBaseURL
        self.defaultModel = try c.decodeIfPresent(String.self, forKey: .defaultModel) ?? Self.defaultModelID
        self.visionModelOverride = try c.decodeIfPresent(String.self, forKey: .visionModelOverride) ?? ""
        self.systemPromptOverride = try c.decodeIfPresent(String.self, forKey: .systemPromptOverride) ?? ""
        self.preferredTranslationLanguage = try c.decodeIfPresent(String.self, forKey: .preferredTranslationLanguage) ?? "简体中文"
        self.pinnedByDefault = try c.decodeIfPresent(Bool.self, forKey: .pinnedByDefault) ?? false
        self.appearance = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? .system
        self.autoCaptureSelectionWhileOpen = try c.decodeIfPresent(Bool.self, forKey: .autoCaptureSelectionWhileOpen) ?? true
        self.restoreLastSessionOnReopen = try c.decodeIfPresent(Bool.self, forKey: .restoreLastSessionOnReopen) ?? true
        self.saveFastModeSessions = try c.decodeIfPresent(Bool.self, forKey: .saveFastModeSessions) ?? false
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.streamTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .streamTimeoutSeconds) ?? 60
        self.companionEnabled = try c.decodeIfPresent(Bool.self, forKey: .companionEnabled) ?? true
        self.companionAnchorMode = try c.decodeIfPresent(CompanionAnchorMode.self, forKey: .companionAnchorMode) ?? .aboveCompanion
        self.companionScale = try c.decodeIfPresent(Double.self, forKey: .companionScale) ?? 1.0
        self.companionVerticalOffset = try c.decodeIfPresent(Double.self, forKey: .companionVerticalOffset) ?? 0.14
        self.companionHeadFollowStrength = try c.decodeIfPresent(Double.self, forKey: .companionHeadFollowStrength) ?? 0.65
        self.companionPersonaEnabled = try c.decodeIfPresent(Bool.self, forKey: .companionPersonaEnabled) ?? true
        self.companionPositionX = try c.decodeIfPresent(Double.self, forKey: .companionPositionX)
        self.companionPositionY = try c.decodeIfPresent(Double.self, forKey: .companionPositionY)
        self.companionModelDirectory = try c.decodeIfPresent(String.self, forKey: .companionModelDirectory) ?? ""
        self.autoAttachScreenOnSend = try c.decodeIfPresent(Bool.self, forKey: .autoAttachScreenOnSend) ?? false
        self.chatBackend = try c.decodeIfPresent(ChatBackendKind.self, forKey: .chatBackend) ?? .openAICompatible
        self.antigravityBinaryPath = try c.decodeIfPresent(String.self, forKey: .antigravityBinaryPath) ?? Self.defaultAntigravityBinary
        self.antigravityModel = try c.decodeIfPresent(String.self, forKey: .antigravityModel) ?? Self.defaultAntigravityModel
        self.antigravityCUModel = try c.decodeIfPresent(String.self, forKey: .antigravityCUModel) ?? Self.defaultAntigravityCUModel
        self.antigravityMode = try c.decodeIfPresent(String.self, forKey: .antigravityMode) ?? "auto"
        self.antigravityWorkingDirectory = try c.decodeIfPresent(String.self, forKey: .antigravityWorkingDirectory) ?? ""
        self.antigravityUseLeanCUAgent = try c.decodeIfPresent(Bool.self, forKey: .antigravityUseLeanCUAgent) ?? true
        self.antigravityAutoApproveCU = try c.decodeIfPresent(Bool.self, forKey: .antigravityAutoApproveCU) ?? true
        self.syncAgySoulCard = try c.decodeIfPresent(Bool.self, forKey: .syncAgySoulCard) ?? true
        self.companionMemoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .companionMemoryEnabled) ?? true
        self.companionProactivity = try c.decodeIfPresent(CompanionProactivity.self, forKey: .companionProactivity) ?? .occasional
        self.obsidianArchiveDirectory = try c.decodeIfPresent(String.self, forKey: .obsidianArchiveDirectory) ?? Self.defaultObsidianArchiveDirectory
        self.ttsBackend = try c.decodeIfPresent(TTSBackendKind.self, forKey: .ttsBackend) ?? .edgeTTS
        self.ttsVoice = try c.decodeIfPresent(String.self, forKey: .ttsVoice) ?? Self.defaultTTSVoice
        self.ttsSpeechBaseURL = try c.decodeIfPresent(String.self, forKey: .ttsSpeechBaseURL) ?? ""
        self.ttsSpeechModel = try c.decodeIfPresent(String.self, forKey: .ttsSpeechModel) ?? Self.defaultTTSSpeechModel
        self.ttsSpeechRate = try c.decodeIfPresent(Double.self, forKey: .ttsSpeechRate) ?? 1.0
        self.companionAccessory = try c.decodeIfPresent(CompanionAccessory.self, forKey: .companionAccessory) ?? .santaHat
        self.companionOutfit = try c.decodeIfPresent(CompanionOutfit.self, forKey: .companionOutfit) ?? .lavenderPajama
        self.musicRhythmEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicRhythmEnabled) ?? true
        self.musicRhythmSource = try c.decodeIfPresent(MusicRhythmSource.self, forKey: .musicRhythmSource) ?? .echoMusic
        self.musicRhythmIntensity = try c.decodeIfPresent(Double.self, forKey: .musicRhythmIntensity) ?? 1.0
        self.moonDigestObsidianDirectory = try c.decodeIfPresent(String.self, forKey: .moonDigestObsidianDirectory) ?? Self.defaultMoonDigestObsidianDirectory
        self.canvasAutoClearOnExit = try c.decodeIfPresent(Bool.self, forKey: .canvasAutoClearOnExit) ?? true
        self.canvasDefaultLaserFade = try c.decodeIfPresent(Bool.self, forKey: .canvasDefaultLaserFade) ?? false
        self.canvasFollowScrollByDefault = try c.decodeIfPresent(Bool.self, forKey: .canvasFollowScrollByDefault) ?? true
        self.canvasDefaultPenWidth = try c.decodeIfPresent(Double.self, forKey: .canvasDefaultPenWidth) ?? 3.6
        self.canvasSnapshotDirectory = try c.decodeIfPresent(String.self, forKey: .canvasSnapshotDirectory) ?? ""
    }

    public var effectiveAntigravityModel: String {
        if antigravityUseLeanCUAgent {
            let cu = antigravityCUModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cu.isEmpty { return cu }
            return Self.defaultAntigravityCUModel
        }
        let m = antigravityModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? Self.defaultAntigravityModel : m
    }

    public func effectiveModel(forVision: Bool) -> String {
        if forVision {
            let trimmed = visionModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let fallback = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? Self.defaultModelID : fallback
    }

    /// Fast Mode (`openAICompatible`) is ephemeral by default so quick lookups and translations
    /// do not accumulate in `sessions.json` unless the user opts in or pins a conversation.
    public func shouldPersistSession(for backend: ChatBackendKind, isPinned: Bool = false) -> Bool {
        if isPinned { return true }
        switch backend {
        case .antigravity:
            return true
        case .openAICompatible:
            return saveFastModeSessions
        }
    }
}
