import SwiftUI
import VesperCore

struct CompanionSettingsTab: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var companion: CompanionPetController
    let affectiveEngine: AffectiveStateEngine
    @Bindable var voiceCoordinator: CompanionVoiceCoordinator
    @Bindable var musicRhythmService: MusicRhythmService
    let onCompanionVisibilityChange: () -> Void
    let onPreviewWhisper: () -> Void

    @State private var auditionMood: CompanionMood = .gentle

    var body: some View {
        Form {
            Section("显示与外观") {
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

            Section("衣橱换装") {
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

            Section("姿态与跟随") {
                SettingsSliderRow(
                    title: "角色缩放",
                    valueText: "\(Int(round(settingsStore.settings.companionScale * 100)))%",
                    value: $settingsStore.settings.companionScale,
                    range: 0.7...1.5,
                    step: 0.05
                ) { newValue in
                    companion.applyScale(newValue)
                }

                SettingsSliderRow(
                    title: "向下偏移",
                    valueText: "\(Int(round(settingsStore.settings.companionVerticalOffset * 100)))%",
                    value: $settingsStore.settings.companionVerticalOffset,
                    range: 0.0...0.35,
                    step: 0.01
                ) { newValue in
                    companion.applyVerticalOffset(newValue)
                }

                SettingsSliderRow(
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

            Section("听歌律动") {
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

                    SettingsSliderRow(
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

            Section("主动轻语与心境") {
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
                            ? "Antigravity 任务提醒：已连接"
                            : "Antigravity 任务提醒：未在 ~/.gemini/config/hooks.json 注册"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .disabled(!settingsStore.settings.companionEnabled)

            Section("语音播报与口型") {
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
                        TextField("语音接口地址（留空复用默认网关）", text: $settingsStore.settings.ttsSpeechBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        TextField("语音模型名（如 tts-1 / Qwen3-TTS-0.6B）", text: $settingsStore.settings.ttsSpeechModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                    }

                    SettingsSliderRow(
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

            Section("角色记忆与归档") {
                let soul = AgySoulBridge.loadSnapshot()
                let cliOK = AgySoulBridge.isMemoryCLIAvailable()

                Toggle("同步本地角色卡与用户档案", isOn: $settingsStore.settings.syncAgySoulCard)
                Toggle("对话结束后自动提炼长期记忆", isOn: $settingsStore.settings.companionMemoryEnabled)
                    .disabled(!settingsStore.settings.syncAgySoulCard)

                HStack(spacing: 8) {
                    Circle()
                        .fill(soul != nil ? GlassTokens.primaryPurple : GlassTokens.stopPlum)
                        .frame(width: 7, height: 7)
                    if let soul {
                        Text("已同步：\(soul.characterName) × \(soul.userName)（手账 \(soul.recentJournals.count) 条 · \(cliOK ? "可写回" : "只读")）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("未检测到本地角色卡，使用内置人设")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                TextField("Obsidian 对话归档目录", text: $settingsStore.settings.obsidianArchiveDirectory, prompt: Text("~/Obsidian/Note/AIcowork/Vesper归档"))
                    .textFieldStyle(.roundedBorder)

                TextField("视频笔记目录", text: $settingsStore.settings.moonDigestObsidianDirectory, prompt: Text("~/Obsidian/Note/MoonDigest"))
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
}
