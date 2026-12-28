import Foundation
import Observation
import OSLog
import ServiceManagement
import VesperCore

enum LaunchAtLoginStatus: Equatable {
    case enabled
    case disabled
    case needsAttention(String)
}

@Observable
@MainActor
final class SettingsStore {
    static let shared = SettingsStore()

    private static let defaultsKey = "vesper.settings.v1"
    private static let apiKeyAccount = "gateway.apiKey"
    private static let launchAgentLabel = "com.guan.vesper"
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "loginItem")

    private let defaults: UserDefaults
    private let secretStore: any SecretStoreProtocol
    private var isApplyingLaunchAtLoginState = false

    private(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    private(set) var launchAtLoginError: String?

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Self.launchAgentLabel).plist")
    }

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

    var antigravityCUStatus: AntigravityCUEnvironmentStatus {
        AntigravityComputerUseProfile.checkEnvironment(agyBinaryPath: settings.antigravityBinaryPath)
    }

    func makeProvider() -> OpenAICompatibleProvider {
        OpenAICompatibleProvider(
            baseURL: settings.baseURL,
            apiKey: apiKey,
            timeoutInterval: settings.streamTimeoutSeconds
        )
    }

    func makeAntigravityProvider(sessionKey: UUID? = nil) -> AntigravityProvider {
        AntigravityProvider(
            binaryPath: settings.antigravityBinaryPath,
            mode: settings.antigravityMode,
            workingDirectory: settings.antigravityWorkingDirectory,
            useLeanCUAgent: settings.antigravityUseLeanCUAgent,
            autoApproveCU: settings.antigravityAutoApproveCU,
            sessionKey: sessionKey
        )
    }

    func makeProvider(for backend: ChatBackendKind, sessionKey: UUID? = nil) -> any AIProviderProtocol {
        switch backend {
        case .openAICompatible:
            return makeProvider()
        case .antigravity:
            return makeAntigravityProvider(sessionKey: sessionKey)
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

    /// Reconciles per-user LaunchAgent (`~/Library/LaunchAgents/com.guan.vesper.plist`).
    /// On macOS 26/27, `SMAppService.mainApp` silently skips self-signed apps without an Apple
    /// TeamIdentifier in `~/Applications` at login, whereas a standard LaunchAgent runs reliably.
    func reconcileLaunchAtLogin() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        let legacyEnabled = (SMAppService.mainApp.status == .enabled)
        if !settings.launchAtLogin && (legacyEnabled || isLaunchAgentInstalledAndCurrent()) {
            setLaunchAtLoginFlagWithoutSync(true)
        }

        if settings.launchAtLogin {
            if !isLaunchAgentInstalledAndCurrent() || legacyEnabled {
                Self.logger.notice("Reconciling LaunchAgent login item (legacySMAppService=\(legacyEnabled)).")
                syncLaunchAtLogin(true)
            } else {
                ensureLaunchAgentEnabledInLaunchd()
                launchAtLoginStatus = .enabled
                launchAtLoginError = nil
            }
        } else {
            if FileManager.default.fileExists(atPath: launchAgentURL.path) || legacyEnabled {
                syncLaunchAtLogin(false)
            } else {
                launchAtLoginStatus = .disabled
                launchAtLoginError = nil
            }
        }
    }

    func refreshLaunchAtLoginStatus() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        if isLaunchAgentInstalledAndCurrent() {
            launchAtLoginStatus = .enabled
            launchAtLoginError = nil
        } else if settings.launchAtLogin {
            launchAtLoginStatus = .needsAttention("偏好已开启，但 LaunchAgent 尚未写入")
        } else {
            launchAtLoginStatus = .disabled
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

    private func currentExecutablePath() -> String? {
        guard let execPath = Bundle.main.executablePath,
              FileManager.default.isExecutableFile(atPath: execPath) else {
            return nil
        }
        return execPath
    }

    private func isLaunchAgentInstalledAndCurrent() -> Bool {
        guard let expectedExec = currentExecutablePath(),
              let data = try? Data(contentsOf: launchAgentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String],
              args.first == expectedExec,
              (plist["RunAtLoad"] as? Bool) == true else {
            return false
        }
        return true
    }

    private func unregisterLegacySMAppServiceIfNeeded() {
        let status = SMAppService.mainApp.status
        if status == .enabled || status == .requiresApproval {
            do {
                try SMAppService.mainApp.unregister()
                Self.logger.notice("Unregistered legacy SMAppService.mainApp login item.")
            } catch {
                Self.logger.warning("Failed to unregister legacy SMAppService.mainApp: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func runLaunchctl(_ arguments: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    private func ensureLaunchAgentEnabledInLaunchd() {
        let domainTarget = "gui/\(getuid())/\(Self.launchAgentLabel)"
        runLaunchctl(["enable", domainTarget])
    }

    private func syncLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        launchAtLoginError = nil
        unregisterLegacySMAppServiceIfNeeded()

        do {
            if enabled {
                guard let execPath = currentExecutablePath() else {
                    throw NSError(domain: "VesperLoginItem", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到 Vesper 可执行路径"])
                }
                let dir = launchAgentURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

                let bundleID = Bundle.main.bundleIdentifier ?? "com.guan.Vesper"
                let plistObject: [String: Any] = [
                    "Label": Self.launchAgentLabel,
                    "AssociatedBundleIdentifiers": [bundleID],
                    "ProgramArguments": [execPath],
                    "RunAtLoad": true,
                    "ProcessType": "Interactive"
                ]
                let data = try PropertyListSerialization.data(
                    fromPropertyList: plistObject,
                    format: .xml,
                    options: 0
                )
                try data.write(to: launchAgentURL, options: .atomic)
                ensureLaunchAgentEnabledInLaunchd()
                launchAtLoginStatus = .enabled
                Self.logger.notice("Installed LaunchAgent at \(self.launchAgentURL.path, privacy: .public)")
            } else {
                let domainTarget = "gui/\(getuid())/\(Self.launchAgentLabel)"
                runLaunchctl(["bootout", domainTarget])
                if FileManager.default.fileExists(atPath: launchAgentURL.path) {
                    try FileManager.default.removeItem(at: launchAgentURL)
                }
                launchAtLoginStatus = .disabled
                Self.logger.notice("Removed LaunchAgent at \(self.launchAgentURL.path, privacy: .public)")
            }
        } catch {
            launchAtLoginError = error.localizedDescription
            launchAtLoginStatus = .needsAttention(error.localizedDescription)
            Self.logger.error("syncLaunchAtLogin(\(enabled)) failed: \(error.localizedDescription, privacy: .public)")
            if enabled {
                setLaunchAtLoginFlagWithoutSync(isLaunchAgentInstalledAndCurrent())
            }
        }
    }
}
