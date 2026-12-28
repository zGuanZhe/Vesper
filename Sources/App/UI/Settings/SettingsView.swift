import AppKit
import ApplicationServices
import KeyboardShortcuts
import ServiceManagement
import SwiftUI
import VesperCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case companion
    case journal
    case gateway
    case general
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .companion: return "桌面伴侣"
        case .journal: return "共同手账"
        case .gateway: return "AI 网关"
        case .general: return "快捷键"
        case .permissions: return "权限与体检"
        }
    }

    var systemImage: String {
        switch self {
        case .companion: return "sparkles"
        case .journal: return "book.closed"
        case .gateway: return "cpu"
        case .general: return "command"
        case .permissions: return "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var companion: CompanionPetController
    let affectiveEngine: AffectiveStateEngine
    @Bindable var voiceCoordinator: CompanionVoiceCoordinator
    @Bindable var musicRhythmService: MusicRhythmService
    let onAppearanceChange: (AppearanceMode) -> Void
    let onCompanionVisibilityChange: () -> Void
    let onPreviewWhisper: () -> Void

    @State private var selectedTab: SettingsTab = .companion
    @State private var isTesting = false
    @State private var testStatus: String?
    @State private var testSucceeded = false
    @State private var isTrusted = AXIsProcessTrusted()
    @State private var showAdvancedPrompt = false
    @State private var showAPIKey = false
    @State private var auditionMood: CompanionMood = .gentle
    @State private var healthSnapshot: CompanionHealthSnapshot?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            tabHeaderBar

            Divider()
                .overlay(GlassTokens.softLilac.opacity(0.22))

            Group {
                switch selectedTab {
                case .companion:
                    companionTab
                case .journal:
                    CompanionJournalView(settingsStore: settingsStore, affectiveEngine: affectiveEngine)
                case .gateway:
                    gatewayTab
                case .general:
                    generalTab
                case .permissions:
                    permissionsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(GlassTokens.primaryPurple)
        .frame(width: 600, height: 540)
        .onAppear {
            isTrusted = AXIsProcessTrusted()
            refreshHealthTelemetry()
        }
    }

    // MARK: - Top Tab Bar

    private var tabHeaderBar: some View {
        HStack(spacing: 8) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.12)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.white : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        isSelected
                            ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.72 : 0.88)
                            : Color.clear,
                        in: Capsule()
                    )
                    .overlay {
                        if isSelected {
                            Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.55), lineWidth: 0.6)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            colorScheme == .dark
                ? Color(red: 0.10, green: 0.08, blue: 0.16).opacity(0.65)
                : Color(red: 0.96, green: 0.94, blue: 1.0).opacity(0.85)
        )
    }

    // MARK: - Companion Tab

    private var companionTab: some View {
        Form {
            Section("显示与位置") {
                Toggle("启用左下角桌面伴侣（Hiyori）", isOn: $settingsStore.settings.companionEnabled)
                    .onChange(of: settingsStore.settings.companionEnabled) { _, _ in
                        onCompanionVisibilityChange()
                    }

                Toggle("启用 Hiyori 伴侣人设（翻译自动隔离，只出纯译文）", isOn: $settingsStore.settings.companionPersonaEnabled)
                Toggle("发送消息默认自动附带当前屏幕截图（⌘I）", isOn: $settingsStore.settings.autoAttachScreenOnSend)

                Picker("头饰装扮", selection: $settingsStore.settings.companionAccessory) {
                    ForEach(CompanionAccessory.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settingsStore.settings.companionAccessory) { _, newValue in
                    companion.applyAccessory(newValue)
                    onCompanionVisibilityChange()
                }
            }

            Section("衣橱换装（不同版型 · 实时原生 Live2D 物理贴图）") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        outfitChip(.lavenderPajama, icon: "moon.stars")
                        outfitChip(.cozyTurtleneck, icon: "snowflake")
                        outfitChip(.sailorUniform, icon: "book.closed")
                    }
                    HStack(spacing: 7) {
                        outfitChip(.laceBlouse, icon: "sparkles")
                        outfitChip(.cozyHoodie, icon: "cloud")
                        outfitChip(.winterCape, icon: "gift")
                    }
                }

                HStack {
                    Text("统一月光淡紫与奶白色系、六种不同服装版型；无需重载模型，顶部菜单栏也可一键换装。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("衣橱目录") {
                        companion.openOutfitsFolder()
                    }
                    .controlSize(.small)
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("姿态与跟随手感（实时生效）") {
                sliderRow(
                    title: "角色缩放",
                    valueText: "\(Int(round(settingsStore.settings.companionScale * 100)))%",
                    value: $settingsStore.settings.companionScale,
                    range: 0.7...1.5,
                    step: 0.05
                ) { newValue in
                    companion.applyScale(newValue)
                }

                sliderRow(
                    title: "向下偏移",
                    valueText: "\(Int(round(settingsStore.settings.companionVerticalOffset * 100)))%",
                    value: $settingsStore.settings.companionVerticalOffset,
                    range: 0.0...0.35,
                    step: 0.01
                ) { newValue in
                    companion.applyVerticalOffset(newValue)
                }

                sliderRow(
                    title: "头部跟随幅度",
                    valueText: "\(Int(round(settingsStore.settings.companionHeadFollowStrength * 100)))%",
                    value: $settingsStore.settings.companionHeadFollowStrength,
                    range: 0.0...1.5,
                    step: 0.05
                ) { newValue in
                    companion.applyHeadFollowStrength(newValue)
                }

                HStack {
                    Text("0% 仅眼球跟随 · 65% 柔和自然 · 100%+ 灵动大幅")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("恢复默认姿态") {
                        settingsStore.settings.companionScale = 1.0
                        settingsStore.settings.companionVerticalOffset = 0.14
                        settingsStore.settings.companionHeadFollowStrength = 0.65
                        companion.applyScale(1.0)
                        companion.applyVerticalOffset(0.14)
                        companion.applyHeadFollowStrength(0.65)
                    }
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("灵魂神态试镜（点击保持，点「常态」还原）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        moodPreviewChip("常态", mood: .gentle)
                        moodPreviewChip("眯眼笑", mood: .happy)
                        moodPreviewChip("害羞", mood: .blush)
                        moodPreviewChip("微鼓脸", mood: .pout)
                        moodPreviewChip("星眸", mood: .star)
                    }
                    HStack(spacing: 6) {
                        moodPreviewChip("思索", mood: .curious)
                        moodPreviewChip("眼眸转暗", mood: .shadow)
                        moodPreviewChip("微泪", mood: .tears)
                        moodPreviewChip("小憩", mood: .sleepy)
                    }
                }
                .onDisappear {
                    if auditionMood != .gentle {
                        auditionMood = .gentle
                        companion.triggerMood(.gentle, durationMs: 0)
                    }
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("听歌律动（原生 Core Audio 进程采集）") {
                Toggle("开启听歌轻摇（随鼓点柔和点头与轻晃）", isOn: $settingsStore.settings.musicRhythmEnabled)
                    .onChange(of: settingsStore.settings.musicRhythmEnabled) { _, _ in
                        musicRhythmService.syncWithSettings()
                    }

                if settingsStore.settings.musicRhythmEnabled {
                    Picker("监听音源", selection: $settingsStore.settings.musicRhythmSource) {
                        ForEach(MusicRhythmSource.allCases) { source in
                            Text(source.displayName).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: settingsStore.settings.musicRhythmSource) { _, _ in
                        musicRhythmService.syncWithSettings()
                    }

                    Text(settingsStore.settings.musicRhythmSource.summaryDescription)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    sliderRow(
                        title: "律动幅度",
                        valueText: "\(Int(round(settingsStore.settings.musicRhythmIntensity * 100)))%",
                        value: $settingsStore.settings.musicRhythmIntensity,
                        range: 0.4...1.5,
                        step: 0.05
                    ) { _ in }

                    HStack(spacing: 8) {
                        Circle()
                            .fill(musicRhythmService.status.isGrooving ? GlassTokens.primaryPurple : GlassTokens.softLilac.opacity(0.6))
                            .frame(width: 7, height: 7)
                        Text(musicRhythmService.status.summaryText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        Button(musicRhythmService.isAuditioning ? "停止试演" : "试看听歌演绎") {
                            musicRhythmService.toggleAuditionGroove()
                        }
                        .controlSize(.small)
                        Button("音频权限") {
                            musicRhythmService.openSystemAudioPrivacySettings()
                        }
                        .controlSize(.small)
                    }
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("主动陪伴与心境引擎（严格护心流）") {
                Picker("轻语主动度", selection: $settingsStore.settings.companionProactivity) {
                    ForEach(CompanionProactivity.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)

                Text(settingsStore.settings.companionProactivity.summaryDescription + "；打字中、全屏应用或勿扰模式自动静音。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                let affect = affectiveEngine.snapshot()
                HStack(spacing: 12) {
                    affectPill("愉悦", value: (affect.valence + 1.0) * 0.5)
                    affectPill("活力", value: affect.energy)
                    affectPill("亲近", value: affect.warmth)
                    Spacer()
                    Button("试看轻语气泡") {
                        onPreviewWhisper()
                    }
                    .controlSize(.small)
                }

                let bridgeOK = ExternalAgentBridge.isAntigravityHookInstalled
                HStack(spacing: 7) {
                    Circle()
                        .fill(bridgeOK ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        .frame(width: 7, height: 7)
                    Text(
                        bridgeOK
                            ? "Antigravity 桌面端任务提醒桥：已连接（原生 Stop Hook · 零轮询）"
                            : "Antigravity 桌面端任务提醒桥：未在 ~/.gemini/config/hooks.json 注册"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("语音播报与真口型（Phase C）") {
                Picker("语音引擎", selection: $settingsStore.settings.ttsBackend) {
                    ForEach(TTSBackendKind.allCases) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }
                .pickerStyle(.segmented)

                Text(settingsStore.settings.ttsBackend.summaryDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                if settingsStore.settings.ttsBackend != .off {
                    if settingsStore.settings.ttsBackend == .edgeTTS {
                        Picker("预设音色", selection: $settingsStore.settings.ttsVoice) {
                            Text("晓伊（温柔少女 · 推荐）").tag("zh-CN-XiaoyiNeural")
                            Text("晓晓（清澈自然）").tag("zh-CN-XiaoxiaoNeural")
                            Text("晓北（活泼轻快）").tag("zh-CN-liaoning-XiaobeiNeural")
                            Text("七海（日语轻柔）").tag("ja-JP-NanamiNeural")
                        }
                    } else {
                        TextField("音色 ID（如 Tingting / alloy / qwen3-hiyori）", text: $settingsStore.settings.ttsVoice)
                            .textFieldStyle(.roundedBorder)
                    }

                    if settingsStore.settings.ttsBackend == .openAISpeech {
                        TextField("Speech Base URL（留空复用 AI 网关；本地 mlx-audio 可填 http://127.0.0.1:8000/v1）", text: $settingsStore.settings.ttsSpeechBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        TextField("语音模型名（如 tts-1 / Qwen3-TTS-0.6B）", text: $settingsStore.settings.ttsSpeechModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                    }

                    sliderRow(
                        title: "语速",
                        valueText: String(format: "%.2fx", settingsStore.settings.ttsSpeechRate),
                        value: $settingsStore.settings.ttsSpeechRate,
                        range: 0.75...1.30,
                        step: 0.05
                    ) { _ in }

                    HStack(spacing: 8) {
                        Button(voiceCoordinator.isSpeaking ? "停止试听" : "试听声线与真口型") {
                            if voiceCoordinator.isSpeaking {
                                voiceCoordinator.stopImmediately()
                            } else {
                                voiceCoordinator.speakSample("你好呀，观～以后回复你的时候，我也能轻声读给你听啰。")
                            }
                        }
                        .controlSize(.small)

                        if let err = voiceCoordinator.lastError {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(GlassTokens.dangerRed)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("统一灵魂与记忆（复用 agy-soul）") {
                let soul = AgySoulBridge.loadSnapshot()
                let cliOK = AgySoulBridge.isMemoryCLIAvailable()

                Toggle("热同步本地 agy-soul 角色卡与用户卡", isOn: $settingsStore.settings.syncAgySoulCard)
                Toggle("对话结束后克制提炼记忆写回 agy-soul", isOn: $settingsStore.settings.companionMemoryEnabled)
                    .disabled(!settingsStore.settings.syncAgySoulCard)

                HStack(spacing: 8) {
                    Circle()
                        .fill(soul != nil ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        .frame(width: 7, height: 7)
                    if let soul {
                        Text("已同步：\(soul.characterName) × \(soul.userName)（手账 \(soul.recentJournals.count) 条 · \(cliOK ? "CLI 可写回" : "仅只读")）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("未检测到 ~/.gemini/config/agy-soul，将使用内置人设")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                TextField("Obsidian 对话归档目录", text: $settingsStore.settings.obsidianArchiveDirectory, prompt: Text("~/Obsidian/Note/AIcowork/Vesper归档"))
                    .textFieldStyle(.roundedBorder)

                TextField("MoonDigest 视频笔记目录", text: $settingsStore.settings.moonDigestObsidianDirectory, prompt: Text("~/Obsidian/Note/MoonDigest"))
                    .textFieldStyle(.roundedBorder)
            }

            Section("Live2D 模型包") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(companion.isLoaded ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        .frame(width: 7, height: 7)
                    Text(companion.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Button("导入模型 (.zip)…") {
                        companion.importLive2DZipInteractively()
                    }
                    .controlSize(.small)

                    if !settingsStore.settings.companionModelDirectory.isEmpty {
                        Button("恢复默认 Hiyori") {
                            companion.resetToDefaultHiyoriModel()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - AI Gateway Tab

    private var gatewayTab: some View {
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

            Section("Antigravity 真身直连（agy CLI · 轻量桌面操控）") {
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

                Toggle("AGY 默认启用极速桌面操控（预载 codex-plus-cu · 跳过重型插件与记忆注入）", isOn: $settingsStore.settings.antigravityUseLeanCUAgent)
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
                    TextField("视觉模型覆盖（自动识屏时切换）", text: $settingsStore.settings.visionModelOverride, prompt: Text("如 glm-5.4 / minimax-m4"))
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

    // MARK: - General & Shortcuts Tab

    private var generalTab: some View {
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
                sliderRow(
                    title: "默认画笔粗细（画板内可按 [ / ] 微调）",
                    valueText: String(format: "%.1f pt", settingsStore.settings.canvasDefaultPenWidth),
                    value: $settingsStore.settings.canvasDefaultPenWidth,
                    range: 2.0...8.0,
                    step: 0.2
                ) { _ in }

                Toggle("退出屏上画板时自动清空笔迹（阅后即焚）", isOn: $settingsStore.settings.canvasAutoClearOnExit)
                Toggle("画板开启墨迹跟随竖直滚动（S 切换）", isOn: $settingsStore.settings.canvasFollowScrollByDefault)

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

    // MARK: - Permissions Tab

    private var permissionsTab: some View {
        Form {
            Section("性能与长期运行体检（Phase D）") {
                if let h = healthSnapshot {
                    HStack(spacing: 12) {
                        healthBadge("常驻内存", value: String(format: "%.0f MB", h.residentMemoryMB), ok: h.residentMemoryMB < 380)
                        healthBadge("本地持久签名", value: h.isPersistentCertSigned ? "已信任" : "临时", ok: h.isPersistentCertSigned)
                        healthBadge("AGY 提醒桥", value: h.antigravityHookInstalled ? "已连" : "未装", ok: h.antigravityHookInstalled)
                        healthBadge("统一灵魂", value: h.agySoulAvailable ? "同步中" : "内置", ok: h.agySoulAvailable)
                        Spacer()
                        Button("重测") {
                            refreshHealthTelemetry()
                        }
                        .controlSize(.small)
                    }
                }
                Text("TTS 与原生端侧听写均按需启动、播完即释，绝不常驻吃死内存。")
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
    }

    // MARK: - Helpers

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

    private func affectPill(_ label: String, value: Double) -> some View {
        let clamped = min(max(value, 0.0), 1.0)
        return HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(GlassTokens.primaryPurple.opacity(0.14))
                    Capsule()
                        .fill(GlassTokens.primaryPurple.opacity(0.82))
                        .frame(width: max(4, geo.size.width * clamped))
                }
            }
            .frame(width: 44, height: 5)
        }
    }

    private func outfitChip(_ outfit: CompanionOutfit, icon: String) -> some View {
        let isSelected = settingsStore.settings.companionOutfit == outfit
        return Button {
            settingsStore.settings.companionOutfit = outfit
            companion.applyOutfit(outfit, celebrate: true)
            onCompanionVisibilityChange()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : GlassTokens.primaryPurple)
                Text(outfit.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.white : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? GlassTokens.primaryPurple.opacity(0.88)
                    : GlassTokens.primaryPurple.opacity(0.11),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    isSelected ? GlassTokens.softLilac.opacity(0.75) : GlassTokens.softLilac.opacity(0.24),
                    lineWidth: 0.6
                )
            }
        }
        .buttonStyle(.plain)
    }

    private func moodPreviewChip(_ title: String, mood: CompanionMood) -> some View {
        let isSelected = auditionMood == mood
        return Button(title) {
            auditionMood = mood
            companion.triggerMood(mood, durationMs: 0)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
        .foregroundStyle(isSelected ? Color.white : GlassTokens.primaryPurple)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            isSelected
                ? GlassTokens.primaryPurple.opacity(0.88)
                : GlassTokens.primaryPurple.opacity(0.12),
            in: Capsule()
        )
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 90, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .onChange(of: value.wrappedValue) { _, newValue in
                    onChange(newValue)
                }
            Text(valueText)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(GlassTokens.primaryPurple)
                .frame(width: 44, alignment: .trailing)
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
