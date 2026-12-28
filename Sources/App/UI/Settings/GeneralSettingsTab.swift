import AppKit
import KeyboardShortcuts
import SwiftUI
import VesperCore

struct GeneralSettingsTab: View {
    @Bindable var settingsStore: SettingsStore
    let onAppearanceChange: (AppearanceMode) -> Void

    var body: some View {
        Form {
            Section("全局快捷键") {
                KeyboardShortcuts.Recorder("呼出聊天框 / 划词捕获：", name: .openVesper)
                KeyboardShortcuts.Recorder("呼出 / 收起屏上画板：", name: .toggleScreenCanvas)
                KeyboardShortcuts.Recorder("框选桌面悬浮贴图：", name: .snipToPin)
                KeyboardShortcuts.Recorder("恢复上次关闭的贴图：", name: .restoreLastPin)
                KeyboardShortcuts.Recorder("关闭全部对话框：", name: .dismissAllCards)
                KeyboardShortcuts.Recorder("区域截图文字识别（OCR）：", name: .captureOCR)
                KeyboardShortcuts.Recorder("切换自动识屏模式：", name: .captureFullScreen)
            }

            Section("屏上画板与桌面贴图") {
                SettingsSliderRow(
                    title: "默认画笔粗细（画板内可按 [ / ] 微调）",
                    valueText: String(format: "%.1f pt", settingsStore.settings.canvasDefaultPenWidth),
                    value: $settingsStore.settings.canvasDefaultPenWidth,
                    range: 2.0...8.0,
                    step: 0.2
                ) { _ in }

                Toggle("退出屏上画板时自动清空笔迹", isOn: $settingsStore.settings.canvasAutoClearOnExit)
                Toggle("笔迹默认跟随页面竖直滚动", isOn: $settingsStore.settings.canvasFollowScrollByDefault)

                HStack(spacing: 8) {
                    TextField(
                        "涂鸦截图保存目录（留空默认桌面）",
                        text: $settingsStore.settings.canvasSnapshotDirectory,
                        prompt: Text("~/Desktop")
                    )
                    .textFieldStyle(.roundedBorder)

                    Button("打开目录") {
                        let url = ScreenOCRService.effectiveScreenshotDirectory(
                            customDirectory: settingsStore.settings.canvasSnapshotDirectory
                        )
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .controlSize(.small)
                }
            }

            Section("外观与交互") {
                Picker("主题模式", selection: $settingsStore.settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settingsStore.settings.appearance) { _, newValue in
                    onAppearanceChange(newValue)
                }

                Toggle("浮卡打开时自动捕获其他应用划词", isOn: $settingsStore.settings.autoCaptureSelectionWhileOpen)
                Toggle("极速模式保留历史聊天记录（非 Antigravity）", isOn: $settingsStore.settings.saveFastModeSessions)
                Toggle("重新打开时保留上次对话", isOn: $settingsStore.settings.restoreLastSessionOnReopen)
                Toggle("聊天框默认置顶（⌘P）", isOn: $settingsStore.settings.pinnedByDefault)
                Toggle("登录 macOS 时自动启动", isOn: $settingsStore.settings.launchAtLogin)

                launchAtLoginStatusRow
            }
        }
        .formStyle(.grouped)
        .onAppear {
            settingsStore.refreshLaunchAtLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            settingsStore.refreshLaunchAtLoginStatus()
        }
    }

    @ViewBuilder
    private var launchAtLoginStatusRow: some View {
        switch settingsStore.launchAtLoginStatus {
        case .enabled:
            Label("已启用开机自启（LaunchAgent 已就绪）", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .needsAttention(let detail):
            HStack(spacing: 8) {
                Label("开机自启需检查：\(detail)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Spacer()
                Button("立即修复") {
                    settingsStore.retryLaunchAtLoginRegistration()
                }
                .controlSize(.small)
                Button("系统登录项") {
                    settingsStore.openLoginItemsSettings()
                }
                .controlSize(.small)
            }
        case .disabled:
            if let error = settingsStore.launchAtLoginError {
                HStack(spacing: 8) {
                    Label("开机自启设置失败：\(error)", systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                    Button("重试") {
                        settingsStore.retryLaunchAtLoginRegistration()
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
