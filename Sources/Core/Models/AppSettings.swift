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
    public var launchAtLogin: Bool
    public var streamTimeoutSeconds: Double

    public static let defaultBaseURL = "http://127.0.0.1:3000/v1"
    public static let defaultModelID = "deepseek-v4.1-flash"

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
        launchAtLogin: Bool = false,
        streamTimeoutSeconds: Double = 60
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
        self.launchAtLogin = launchAtLogin
        self.streamTimeoutSeconds = streamTimeoutSeconds
    }

    public func effectiveModel(forVision: Bool) -> String {
        if forVision {
            let trimmed = visionModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let fallback = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? Self.defaultModelID : fallback
    }
}
