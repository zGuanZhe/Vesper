import AppKit
import ApplicationServices
import KeyboardShortcuts
import SwiftUI
import GlintCore

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    let onAppearanceChange: (AppearanceMode) -> Void

    @State private var isTesting = false
    @State private var testStatus: String?
    @State private var testSucceeded = false
    @State private var isTrusted = AXIsProcessTrusted()
    @State private var showAdvancedPrompt = false
    @State private var showAPIKey = false

    var body: some View {
        Form {
            Section("快捷键") {
                KeyboardShortcuts.Recorder("发起新对话 / 划词捕获：", name: .openGlint)
                KeyboardShortcuts.Recorder("截图文字识别（OCR）：", name: .captureOCR)
                KeyboardShortcuts.Recorder("附加全屏截图并提问：", name: .captureFullScreen)
            }

            Section("AI 网关（OpenAI 兼容）") {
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
                    .help("从剪贴板粘贴 API Key")
                }

                HStack {
                    if !settingsStore.availableModels.isEmpty {
                        Picker("默认模型", selection: $settingsStore.settings.defaultModel) {
                            ForEach(settingsStore.availableModels) { model in
                                Text(model.id).tag(model.id)
                            }
                        }
                    } else {
                        TextField("默认模型", text: $settingsStore.settings.defaultModel, prompt: Text("deepseek-v4.1-flash"))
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
                            .foregroundStyle(testSucceeded ? .green : .orange)
                        Text(testStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    TextField("视觉模型覆盖（识图时自动切换）", text: $settingsStore.settings.visionModelOverride, prompt: Text("可选，如 glm-5.4 / gpt-4o"))
                        .textFieldStyle(.roundedBorder)
                    Text("留空则沿用默认模型；若网关中部分渠道不支持识图，建议在此指定支持视觉的模型。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                TextField("默认译入语言", text: $settingsStore.settings.preferredTranslationLanguage, prompt: Text("简体中文"))
                    .textFieldStyle(.roundedBorder)

                DisclosureGroup("自定义系统提示词", isExpanded: $showAdvancedPrompt) {
                    TextEditor(text: $settingsStore.settings.systemPromptOverride)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 84)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            Section("体验与外观") {
                Picker("外观", selection: $settingsStore.settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settingsStore.settings.appearance) { _, newValue in
                    onAppearanceChange(newValue)
                }

                Toggle("浮卡打开时自动捕获其他应用划词", isOn: $settingsStore.settings.autoCaptureSelectionWhileOpen)
                Toggle("重新打开时保留上次对话", isOn: $settingsStore.settings.restoreLastSessionOnReopen)
                Toggle("默认置顶", isOn: $settingsStore.settings.pinnedByDefault)
                Toggle("登录时自动启动", isOn: $settingsStore.settings.launchAtLogin)
            }

            Section("系统权限") {
                HStack {
                    Label(
                        isTrusted ? "辅助功能已授权" : "需要辅助功能权限（用于跨应用划词与回答内引用）",
                        systemImage: isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
                    )
                    .foregroundStyle(isTrusted ? .green : .orange)

                    Spacer()

                    Button("刷新") {
                        isTrusted = AXIsProcessTrusted()
                    }

                    if !isTrusted {
                        Button("去授权") {
                            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                            AXIsProcessTrustedWithOptions(options)
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 540)
        .onAppear {
            isTrusted = AXIsProcessTrusted()
        }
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
