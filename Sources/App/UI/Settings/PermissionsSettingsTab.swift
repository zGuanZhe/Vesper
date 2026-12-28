import AppKit
import ApplicationServices
import SwiftUI
import VesperCore

struct PermissionsSettingsTab: View {
    @State private var isTrusted = AXIsProcessTrusted()
    @State private var healthSnapshot: CompanionHealthSnapshot?

    var body: some View {
        Form {
            Section("运行状态体检") {
                if let h = healthSnapshot {
                    HStack(spacing: 12) {
                        healthBadge("常驻内存", value: String(format: "%.0f MB", h.residentMemoryMB), ok: h.residentMemoryMB < 380)
                        healthBadge("本地持久签名", value: h.isPersistentCertSigned ? "已信任" : "临时", ok: h.isPersistentCertSigned)
                        healthBadge("AGY 提醒桥", value: h.antigravityHookInstalled ? "已连" : "未装", ok: h.antigravityHookInstalled)
                        healthBadge("角色记忆", value: h.agySoulAvailable ? "同步中" : "内置", ok: h.agySoulAvailable)
                        Spacer()
                        Button("重测") {
                            refreshHealthTelemetry()
                        }
                        .controlSize(.small)
                    }
                }
                Text("语音播报与听写均按需启动，结束后自动释放资源。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Section("辅助功能（跨应用划词）") {
                HStack(spacing: 10) {
                    Image(systemName: isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(isTrusted ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isTrusted ? "辅助功能已授权" : "尚未授予辅助功能权限")
                            .font(.subheadline.weight(.medium))
                        Text("用于在其他应用中划词自动附着，以及在回复内划词开分支。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("屏幕录制（自动识屏与 OCR）") {
                HStack(spacing: 10) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 18))
                        .foregroundStyle(GlassTokens.softLilac)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("录屏权限")
                            .font(.subheadline.weight(.medium))
                        Text("首次使用自动识屏（⌘I）或截图识字（⌥S）时，macOS 会弹出授权确认。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section("本地数据") {
                LabeledContent("历史对话存档", value: "~/Library/Application Support/Vesper/sessions.json")
                    .font(.caption)
                LabeledContent("桌面伴侣资源", value: "~/Library/Application Support/Vesper/Companion/")
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            isTrusted = AXIsProcessTrusted()
            refreshHealthTelemetry()
        }
    }

    private func refreshHealthTelemetry() {
        let agyOK = AgySoulBridge.loadSnapshot() != nil
        let hookOK = ExternalAgentBridge.isAntigravityHookInstalled
        Task.detached(priority: .utility) {
            let snap = CompanionHealthSnapshot.capture(
                agySoulAvailable: agyOK,
                antigravityHookInstalled: hookOK
            )
            await MainActor.run {
                self.healthSnapshot = snap
            }
        }
    }

    private func healthBadge(_ title: String, value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Circle()
                    .fill(ok ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                    .frame(width: 6, height: 6)
                Text(value)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
        }
    }
}
