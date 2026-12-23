import Foundation
import Observation
import ServiceManagement
import VesperCore

@Observable
@MainActor
final class SettingsStore {
    static let shared = SettingsStore()

    private static let defaultsKey = "vesper.settings.v1"
    private static let apiKeyAccount = "gateway.apiKey"

    private let defaults: UserDefaults
    private let secretStore: any SecretStoreProtocol

    var settings: AppSettings {
        didSet {
            saveSettings()
            if settings.launchAtLogin != oldValue.launchAtLogin {
                syncLaunchAtLogin(settings.launchAtLogin)
            }
        }
    }

    var apiKey: String {
        didSet {
            secretStore.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), account: Self.apiKeyAccount)
        }
    }

    var availableModels: [ModelDescriptor] = []

    init(
        defaults: UserDefaults = .standard,
        secretStore: any SecretStoreProtocol = LocalFileSecretStore.shared
    ) {
        self.defaults = defaults
        self.secretStore = secretStore

        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }
        self.apiKey = secretStore.get(account: Self.apiKeyAccount) ?? ""
    }

    var isAntigravityCLIInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: settings.antigravityBinaryPath)
    }

    func makeProvider() -> OpenAICompatibleProvider {
        OpenAICompatibleProvider(
            baseURL: settings.baseURL,
            apiKey: apiKey,
            timeoutInterval: settings.streamTimeoutSeconds
        )
    }

    func makeProvider(for backend: ChatBackendKind) -> any AIProviderProtocol {
        switch backend {
        case .openAICompatible:
            return makeProvider()
        case .antigravity:
            return AntigravityProvider(
                binaryPath: settings.antigravityBinaryPath,
                mode: settings.antigravityMode,
                workingDirectory: settings.antigravityWorkingDirectory
            )
        }
    }

    func fetchModels() async throws -> [ModelDescriptor] {
        let models = try await makeProvider().listModels()
        availableModels = models
        return models
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    private func syncLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled {
                    try service.unregister()
                }
            }
        } catch {
            // Silently reflect actual state if user cancelled or bundle isn't installed in /Applications yet.
            settings.launchAtLogin = (service.status == .enabled)
        }
    }
}
