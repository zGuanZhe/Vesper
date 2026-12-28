import AppKit
import SwiftUI
import VesperCore

struct GatewaySettingsTab: View {
    @Bindable var settingsStore: SettingsStore

    @State private var isTesting = false
    @State private var testStatus: String?
    @State private var testSucceeded = false
    @State private var showAdvancedPrompt = false
    @State private var showAPIKey = false

    var body: some View {
        Form {
            Section("默认对话引擎") {
                Picker("新对话默认引擎", selection: $settingsStore.settings.chatBackend) {
                    ForEach(ChatBackendKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                Text("顶栏模型胶囊可随时切换引擎；日常翻译动作固定走极速网关以保证毫秒级无污染输出。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Section("Antigravity 桌面操控（AGY）") {
                let cuStatus = settingsStore.antigravityCUStatus
                HStack(spacing: 6) {
                    Circle()
                        .fill(cuStatus.isReadyForComputerUse ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        .frame(width: 7, height: 7)
                    Text(cuStatus.statusSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !cuStatus.codexPlusInstalled {
                        Button("下载 / 检查 Codex++") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
                        }
                        .controlSize(.small)
                    } else {
                        Button("刷新操控配置") {
                            AntigravityComputerUseProfile.ensureInstalled()
                            AntigravityWarmSessionPool.shared.shutdownAll()
                        }
                        .controlSize(.small)
                    }
                }

                Toggle("启用轻量桌面操控配置（极速响应）", isOn: $settingsStore.settings.antigravityUseLeanCUAgent)
                Toggle("操控工具自动放行（高危动作仍先停下征询）", isOn: $settingsStore.settings.antigravityAutoApproveCU)
                    .disabled(!settingsStore.settings.antigravityUseLeanCUAgent)

                if settingsStore.settings.antigravityUseLeanCUAgent {
                    Picker("极速操控模型", selection: $settingsStore.settings.antigravityCUModel) {
                        ForEach(AntigravityProvider.curatedModels) { model in
                            Text(model.displayName).tag(model.id)
                        }
                    }
                } else {
                    Picker("Antigravity 模型", selection: $settingsStore.settings.antigravityModel) {
                        ForEach(AntigravityProvider.curatedModels) { model in
                            Text(model.displayName).tag(model.id)
                        }
                    }
                }

                Picker("执行权限模式", selection: $settingsStore.settings.antigravityMode) {
                    Text("自动（auto）").tag("auto")
                    Text("自动接受编辑（accept-edits）").tag("accept-edits")
                    Text("仅规划（plan）").tag("plan")
                }

                TextField("CLI 路径", text: $settingsStore.settings.antigravityBinaryPath, prompt: Text("/opt/homebrew/bin/agy"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))

                TextField("默认工作目录（可选）", text: $settingsStore.settings.antigravityWorkingDirectory, prompt: Text("留空则使用主目录 ~"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
            }

            Section("OpenAI 兼容网关（极速对话 / 翻译 / 识屏）") {
                TextField("Base URL", text: $settingsStore.settings.baseURL, prompt: Text("http://127.0.0.1:3000/v1"))
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 6) {
                    if showAPIKey {
                        TextField("API Key", text: $settingsStore.apiKey, prompt: Text("sk-...（保存在本地 0600 文件）"))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                    } else {
                        SecureField("API Key", text: $settingsStore.apiKey, prompt: Text("sk-...（保存在本地 0600 文件）"))
                            .textFieldStyle(.roundedBorder)
                    }

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                    }
                    .help(showAPIKey ? "隐藏密钥" : "显示密钥")

                    Button("粘贴") {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            settingsStore.apiKey = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }

                HStack {
                    if !settingsStore.availableModels.isEmpty {
                        Picker("默认对话模型", selection: $settingsStore.settings.defaultModel) {
                            ForEach(settingsStore.availableModels) { model in
                                Text(model.id).tag(model.id)
                            }
                        }
                    } else {
                        TextField("默认对话模型", text: $settingsStore.settings.defaultModel, prompt: Text("deepseek-v4.1-flash"))
                            .textFieldStyle(.roundedBorder)
                    }

                    Button {
                        Task { await testConnectionAndFetchModels() }
                    } label: {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("拉取模型")
                        }
                    }
                    .disabled(isTesting)
                }

                if let testStatus {
                    HStack(spacing: 6) {
                        Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testSucceeded ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        Text(testStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("视觉与提示词") {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("视觉模型（识屏 / 截图时使用）", text: $settingsStore.settings.visionModelOverride, prompt: Text("如 glm-5.4 / minimax-m4"))
                        .textFieldStyle(.roundedBorder)
                    Text("开启自动识屏或发送截图时自动切换到此模型，避免纯文本渠道丢图。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                TextField("默认译入语言", text: $settingsStore.settings.preferredTranslationLanguage, prompt: Text("简体中文"))
                    .textFieldStyle(.roundedBorder)

                DisclosureGroup("自定义系统提示词（留空则使用 Hiyori 人设）", isExpanded: $showAdvancedPrompt) {
                    TextEditor(text: $settingsStore.settings.systemPromptOverride)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 86)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(GlassTokens.primaryPurple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .formStyle(.grouped)
    }

    private func testConnectionAndFetchModels() async {
        isTesting = true
        defer { isTesting = false }
        let start = Date()
        do {
            let models = try await settingsStore.fetchModels()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            testSucceeded = true
            testStatus = "连接成功（\(ms)ms），已拉取 \(models.count) 个模型。"
            if !models.contains(where: { $0.id == settingsStore.settings.defaultModel }),
               let first = models.first {
                settingsStore.settings.defaultModel = first.id
            }
        } catch {
            testSucceeded = false
            testStatus = error.localizedDescription
        }
    }
}
