import Foundation
import Observation
import OSLog
import ServiceManagement
import VesperCore

@Observable
@MainActor
final class SettingsStore {
    static let shared = SettingsStore()

    private static let defaultsKey = "vesper.settings.v1"
    private static let apiKeyAccount = "gateway.apiKey"
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "loginItem")

    private let defaults: UserDefaults
    private let secretStore: any SecretStoreProtocol
    private var isApplyingLaunchAtLoginState = false

    private(set) var launchAtLoginStatus: SMAppService.Status = .notRegistered
    private(set) var launchAtLoginError: String?

    var settings: AppSettings {
        didSet {
            saveSettings()
            if !isApplyingLaunchAtLoginState, settings.launchAtLogin != oldValue.launchAtLogin {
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

    func reconcileLaunchAtLogin() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let service = SMAppService.mainApp
        let status = service.status
        launchAtLoginStatus = status

        if settings.launchAtLogin {
            if status == .notRegistered || status == .notFound {
                Self.logger.notice("Preference launchAtLogin is true but SMAppService status=\(status.rawValue); registering.")
                syncLaunchAtLogin(true)
            } else if status == .requiresApproval {
                launchAtLoginError = nil
                Self.logger.notice("SMAppService.mainApp requires approval in System Settings.")
            } else if status == .enabled {
                launchAtLoginError = nil
                Self.logger.info("SMAppService.mainApp is enabled.")
            } else {
                launchAtLoginError = "当前应用状态异常（status=\(status.rawValue)）。"
                Self.logger.error("Unexpected SMAppService.mainApp status: \(status.rawValue)")
            }
        } else if status == .enabled {
            setLaunchAtLoginFlagWithoutSync(true)
        }
    }

    func refreshLaunchAtLoginStatus() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let status = SMAppService.mainApp.status
        launchAtLoginStatus = status
        if status == .enabled || status == .requiresApproval {
            launchAtLoginError = nil
        }
    }

    func retryLaunchAtLoginRegistration() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        setLaunchAtLoginFlagWithoutSync(true)
        syncLaunchAtLogin(true)
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func setLaunchAtLoginFlagWithoutSync(_ value: Bool) {
        guard settings.launchAtLogin != value else { return }
        isApplyingLaunchAtLoginState = true
        defer { isApplyingLaunchAtLoginState = false }
        settings.launchAtLogin = value
    }

    private func syncLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let service = SMAppService.mainApp
        launchAtLoginError = nil
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else {
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
            }
            let updatedStatus = service.status
            launchAtLoginStatus = updatedStatus
            Self.logger.info("syncLaunchAtLogin(\(enabled)) completed; status=\(updatedStatus.rawValue)")
            if enabled && updatedStatus != .enabled && updatedStatus != .requiresApproval {
                setLaunchAtLoginFlagWithoutSync(false)
                launchAtLoginError = "注册未生效（status=\(updatedStatus.rawValue)）。"
            }
        } catch {
            let updatedStatus = service.status
            launchAtLoginStatus = updatedStatus
            launchAtLoginError = error.localizedDescription
            Self.logger.error("syncLaunchAtLogin(\(enabled)) failed: \(error.localizedDescription, privacy: .public); status=\(updatedStatus.rawValue)")
            if enabled {
                setLaunchAtLoginFlagWithoutSync(updatedStatus == .enabled || updatedStatus == .requiresApproval)
            } else {
                setLaunchAtLoginFlagWithoutSync(updatedStatus == .enabled)
            }
        }
    }
}
