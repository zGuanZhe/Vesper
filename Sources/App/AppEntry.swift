import AppKit
import OSLog
import SwiftUI
import VesperCore

@main
struct VesperApp {
    static func main() {
        // Prevent duplicate overlapping instances if LaunchAgent and manual launch race.
        if let bundleID = Bundle.main.bundleIdentifier {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ownPID && !$0.isTerminated }
            if !others.isEmpty {
                exit(0)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let whisperLogger = Logger(subsystem: "com.guan.Vesper", category: "whisper")

    private let settingsStore = SettingsStore.shared
    private let workspace = CardWorkspaceManager()
    private let companion = CompanionPetController()
    private let affectiveEngine = AffectiveStateEngine(persistenceURL: AffectiveStateEngine.defaultPersistenceURL)
    private let ambientMonitor = AmbientContextMonitor()
    private let whisperController = CompanionWhisperController()
    private let externalAgentBridge = ExternalAgentBridge()
    private let voiceCoordinator = CompanionVoiceCoordinator()
    private let musicRhythmService = MusicRhythmService()
    private let pinnedSnips = PinnedSnipManager()
    private lazy var screenCanvas = ScreenCanvasController(pinnedSnips: pinnedSnips)
    private let hotkeys = HotkeyController()
    private var deferredWhisperWorkItem: DispatchWorkItem?
    private var statusItem: NSStatusItem?
    private var restoreLastPinMenuItem: NSMenuItem?
    private var closeAllPinsMenuItem: NSMenuItem?
    private var companionToggleMenuItem: NSMenuItem?
    private var santaHatMenuItem: NSMenuItem?
    private var outfitMenuItems: [CompanionOutfit: NSMenuItem] = [:]
    private var settingsWindow: NSWindow?
    #if DEBUG
    private var debugTuner: DebugGlassTunerController?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        workspace.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        workspace.companionHeadAnchorProvider = { [weak self] in
            self?.companion.headAnchorFrame
        }
        workspace.onCompanionStreamingChanged = { [weak self] streaming in
            self?.companion.setStreaming(streaming)
        }
        workspace.onCompanionSpeechDelta = { [weak self] delta in
            self?.companion.handleAssistantDelta(delta)
        }
        workspace.onCompanionMood = { [weak self] mood in
            guard let self else { return }
            self.companion.triggerMood(mood)
            self.affectiveEngine.recordMood(mood)
            self.companion.applyAffectiveBaseline(self.affectiveEngine.live2DBaseline())
        }
        workspace.onCompanionNudge = { [weak self] kind in
            self?.companion.nudge(kind)
        }
        workspace.onTurnCompleted = { [weak self] info in
            self?.handleTurnCompleted(info)
        }
        workspace.onSpeechTurnBegan = { [weak self] actionTag in
            self?.voiceCoordinator.beginAssistantTurn(actionTag: actionTag)
        }
        workspace.onSpeechDelta = { [weak self] delta, actionTag in
            self?.voiceCoordinator.pushAssistantDelta(delta, actionTag: actionTag)
        }
        workspace.onSpeechTurnFinished = { [weak self] actionTag in
            self?.voiceCoordinator.finishAssistantTurn(actionTag: actionTag)
        }
        workspace.onBargeIn = { [weak self] in
            self?.voiceCoordinator.stopImmediately()
        }
        voiceCoordinator.onAudioLipSync = { [weak self] openY, formDelta in
            self?.companion.setAudioLipSync(openY: openY, formDelta: formDelta)
        }
        musicRhythmService.onRhythmFrame = { [weak self] frame, intensity in
            self?.companion.setMusicRhythm(frame, intensity: intensity)
        }
        workspace.onCardVisibilityChanged = { [weak self] isOpen in
            guard let self else { return }
            self.companion.setChatVisible(isOpen)
            if isOpen {
                self.whisperController.dismiss(animated: true)
            }
        }
        workspace.onRequestToggleScreenCanvas = { [weak self] in
            guard let self else { return }
            let primary = self.workspace.primaryController
            if primary.isVisible && !primary.coordinator.hasActiveContent && !primary.coordinator.isStreaming {
                primary.hide()
            }
            self.screenCanvas.toggle()
        }
        workspace.onRequestSnipToPin = { [weak self] in
            guard let self else { return }
            let primary = self.workspace.primaryController
            if primary.isVisible && !primary.coordinator.hasActiveContent && !primary.coordinator.isStreaming {
                primary.hide()
            }
            self.screenCanvas.openDirectlyForSnip()
        }

        companion.onCompanionMoved = { [weak self] headFrame in
            self?.workspace.companionDidMove(to: headFrame)
            self?.whisperController.reposition(above: headFrame)
        }
        companion.onTapCompanion = { [weak self] in
            guard let self, self.whisperController.isShowingWhisper else { return }
            self.whisperController.dismiss(animated: true)
            self.companion.nudge("attentive")
        }

        whisperController.onTapWhisper = { [weak self] whisper in
            self?.handleTapWhisper(whisper)
        }
        whisperController.onJumpToExternalApp = { [weak self] bundleID in
            self?.activateExternalApp(bundleID: bundleID)
        }
        whisperController.onVisibilityChanged = { [weak self] visible in
            self?.companion.setWhisperVisible(visible)
        }

        ambientMonitor.onWakeReturn = { [weak self] awaySeconds in
            self?.handleWakeReturn(awaySeconds: awaySeconds)
        }

        ambientMonitor.onPeriodicCalmTick = { [weak self] in
            self?.handlePeriodicCalmTick()
        }

        externalAgentBridge.onEvent = { [weak self] event in
            self?.handleExternalAgentEvent(event)
        }
        externalAgentBridge.start()

        #if DEBUG
        let tuner = DebugGlassTunerController { [weak self] mockState in
            self?.workspace.applyMockState(mockState)
        }
        self.debugTuner = tuner
        #endif

        setupStatusItem()

        hotkeys.onOpenVesper = { [weak self] in
            self?.workspace.togglePrimaryFromHotkey()
        }
        hotkeys.onDismissAllCards = { [weak self] in
            self?.screenCanvas.close()
            self?.workspace.dismissAllCards()
        }
        hotkeys.onCaptureOCR = { [weak self] in
            self?.workspace.triggerOCRCapture()
        }
        hotkeys.onCaptureFullScreen = { [weak self] in
            self?.workspace.triggerFullScreenCapture()
        }
        hotkeys.onToggleScreenCanvas = { [weak self] in
            self?.screenCanvas.toggle()
        }
        hotkeys.onSnipToPin = { [weak self] in
            self?.screenCanvas.openDirectlyForSnip()
        }
        hotkeys.onRestoreLastPin = { [weak self] in
            self?.screenCanvas.restoreLastClosedPin()
        }
        screenCanvas.onAskHiyoriWithImage = { [weak self] image in
            self?.workspace.openPrimaryWithAnnotatedImage(image)
        }
        pinnedSnips.onAskHiyoriWithImage = { [weak self] image in
            self?.workspace.openPrimaryWithAnnotatedImage(image)
        }
        pinnedSnips.onStateChanged = { [weak self] openCount, closedCount in
            self?.syncPinnedSnipsMenuItems(openCount: openCount, closedCount: closedCount)
            self?.screenCanvas.syncPinHistoryState()
        }
        screenCanvas.onVisibilityChanged = { [weak self] isOpen in
            if isOpen {
                self?.whisperController.dismiss(animated: true)
            }
        }
        #if DEBUG
        hotkeys.onToggleDebugTuner = { [weak self] in
            self?.debugTuner?.toggle()
        }
        #endif
        hotkeys.register()

        companion.syncWithSettings()
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        musicRhythmService.syncWithSettings()
        whisperController.updateAppearance(settingsStore.settings.appearance)
        syncCompanionMenuTitle()
        syncSantaHatMenuTitle()
        syncOutfitMenuCheckmarks()
        settingsStore.reconcileLaunchAtLogin()
        scheduleStartupGreetingIfNeeded()
        ScreenOCRService.shared.warmUpIfStale()
        MoonDigestBridge.warmUpHubIfInstalled()
        if settingsStore.settings.antigravityUseLeanCUAgent {
            AntigravityComputerUseProfile.ensureInstalled()
        }
    }

    // MARK: - Phase B Restrained Proactive Companion

    private func scheduleStartupGreetingIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.settingsStore.settings.companionEnabled,
                      self.settingsStore.settings.companionPersonaEnabled else { return }
                let context = self.ambientMonitor.currentFlowContext(isChatCardOpen: self.workspace.hasAnyVisibleCard)
                let userName = AgySoulBridge.loadSnapshot()?.userName ?? "观"
                guard let whisper = self.affectiveEngine.evaluateStartupGreeting(
                    context: context,
                    proactivity: self.settingsStore.settings.companionProactivity,
                    userName: userName
                ) else {
                    Self.whisperLogger.info("startupGreeting skipped (proactivity=\(self.settingsStore.settings.companionProactivity.rawValue, privacy: .public), focusProtected=\(context.isFocusProtected))")
                    return
                }
                if context.isTypingRecently {
                    Self.whisperLogger.info("startupGreeting deferred for typing")
                    self.scheduleDeferredExternalWhisper(whisper, remainingRetries: 3)
                } else {
                    self.presentWhisper(whisper)
                    self.companion.applyAffectiveBaseline(self.affectiveEngine.live2DBaseline())
                }
            }
        }
    }

    private func handleTurnCompleted(_ info: TurnCompletionInfo) {
        guard info.actionTag != "translate" else { return }
        affectiveEngine.recordConversationTurn(wasSubstantive: info.wasSubstantive)
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())

        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled else { return }

        // Only whisper long-task completions when user isn't actively staring at Vesper as frontmost app.
        let vesperIsFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        let isCardEffectivelyOpen = workspace.hasAnyVisibleCard && vesperIsFrontmost
        let context = ambientMonitor.currentFlowContext(isChatCardOpen: isCardEffectivelyOpen)
        if let whisper = affectiveEngine.evaluateLongTaskCompletion(
            durationSeconds: info.durationSeconds,
            backend: info.backend,
            context: context,
            proactivity: settingsStore.settings.companionProactivity
        ) {
            presentWhisper(whisper)
        }
    }

    private func handleWakeReturn(awaySeconds: TimeInterval) {
        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled else { return }
        let context = ambientMonitor.currentFlowContext(isChatCardOpen: workspace.hasAnyVisibleCard)
        let userName = AgySoulBridge.loadSnapshot()?.userName ?? "观"
        if let whisper = affectiveEngine.evaluateWakeGreeting(
            awaySeconds: awaySeconds,
            context: context,
            proactivity: settingsStore.settings.companionProactivity,
            userName: userName
        ) {
            presentWhisper(whisper)
            companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        }
    }

    private func handlePeriodicCalmTick() {
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled,
              settingsStore.settings.syncAgySoulCard else { return }

        let context = ambientMonitor.currentFlowContext(isChatCardOpen: workspace.hasAnyVisibleCard)
        let soul = AgySoulBridge.loadSnapshot()
        if let whisper = affectiveEngine.evaluateMemoryRevisit(
            soulSnapshot: soul,
            context: context,
            proactivity: settingsStore.settings.companionProactivity
        ) {
            presentWhisper(whisper)
        }
    }

    private func presentWhisper(_ whisper: CompanionWhisper) {
        deferredWhisperWorkItem?.cancel()
        deferredWhisperWorkItem = nil
        companion.triggerMood(whisper.mood, durationMs: Int(whisper.displayDuration * 1000))
        whisperController.show(whisper, above: companion.headAnchorFrame)
    }

    private func handleTapWhisper(_ whisper: CompanionWhisper) {
        workspace.openPrimaryFromWhisper(followUpHint: whisper.followUpHint)
    }

    private func activateExternalApp(bundleID: String) {
        guard !bundleID.isEmpty,
              let targetApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) else {
            return
        }
        targetApp.activate(options: [.activateAllWindows])
    }

    private func handleExternalAgentEvent(_ event: ExternalAgentEvent) {
        guard settingsStore.settings.companionEnabled else { return }
        let context = ambientMonitor.currentFlowContext(isChatCardOpen: workspace.hasAnyVisibleCard)
        let isVesperCLIStreaming = workspace.allControllers.contains {
            $0.coordinator.isStreaming && $0.coordinator.sessionBackend == .antigravity
        }
        let reaction = affectiveEngine.evaluateExternalAgentEvent(
            event,
            frontmostBundleID: ambientMonitor.frontmostBundleID,
            isVesperStreamingCLI: isVesperCLIStreaming,
            context: context,
            proactivity: settingsStore.settings.companionProactivity
        )

        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        switch reaction {
        case .ignore:
            Self.whisperLogger.info("externalEvent \(event.kind.rawValue, privacy: .public) -> ignore")
        case .subtleMoodOnly(let mood):
            Self.whisperLogger.info("externalEvent \(event.kind.rawValue, privacy: .public) dur=\(event.durationSeconds ?? -1) fg=\(self.ambientMonitor.frontmostBundleID, privacy: .public) -> subtleMood(\(mood.rawValue, privacy: .public))")
            companion.triggerMood(mood, durationMs: 3600, isExplicit: false)
        case .whisper(let whisper):
            presentWhisper(whisper)
        case .deferForTyping(let whisper):
            Self.whisperLogger.info("externalEvent \(event.kind.rawValue, privacy: .public) -> deferForTyping")
            scheduleDeferredExternalWhisper(whisper, remainingRetries: 3)
        }
    }

    private func scheduleDeferredExternalWhisper(_ whisper: CompanionWhisper, remainingRetries: Int) {
        deferredWhisperWorkItem?.cancel()
        guard remainingRetries > 0 else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.settingsStore.settings.companionEnabled else { return }
                // Cancel silently if user already switched back to the target app (e.g. Antigravity).
                if let targetID = whisper.targetBundleID, targetID == self.ambientMonitor.frontmostBundleID {
                    return
                }
                let ctx = self.ambientMonitor.currentFlowContext(isChatCardOpen: self.workspace.hasAnyVisibleCard)
                if ctx.isChatCardOpen || ctx.isFullscreenAppActive || ctx.isDoNotDisturbActive {
                    return
                }
                if ctx.isTypingRecently {
                    self.scheduleDeferredExternalWhisper(whisper, remainingRetries: remainingRetries - 1)
                } else {
                    self.presentWhisper(whisper)
                }
            }
        }
        deferredWhisperWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: item)
    }

    private func previewWhisperFromSettings() {
        guard settingsStore.settings.companionEnabled else { return }
        let soul = settingsStore.settings.syncAgySoulCard ? AgySoulBridge.loadSnapshot() : nil
        let topic = AffectiveStateEngine.extractRecentMemoryTopic(from: soul)
        presentWhisper(affectiveEngine.makePreviewWhisper(topic: topic))
    }

    private func setupMainMenu() {
        // Accessory (LSUIElement) apps still need a mainMenu with Edit commands
        // so Cmd+C / Cmd+V / Cmd+X / Cmd+A / Cmd+Z route into TextField, SecureField, and NSTextView.
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 Vesper", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Vesper")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Vesper（⌥A 呼出 · ⌥W 画板 · ⌥P 贴图 · ⌥D 全关）"
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "发起新对话", action: #selector(handleOpenCard), keyEquivalent: "a")
        openItem.keyEquivalentModifierMask = [.option]
        openItem.target = self
        menu.addItem(openItem)

        let canvasItem = NSMenuItem(title: "屏上画板（随手圈画）", action: #selector(handleToggleScreenCanvas), keyEquivalent: "w")
        canvasItem.keyEquivalentModifierMask = [.option]
        canvasItem.target = self
        menu.addItem(canvasItem)

        let snipPinItem = NSMenuItem(title: "框选桌面悬浮贴图", action: #selector(handleSnipToPin), keyEquivalent: "p")
        snipPinItem.keyEquivalentModifierMask = [.option]
        snipPinItem.target = self
        menu.addItem(snipPinItem)

        let restorePinItem = NSMenuItem(title: "恢复上次关闭的桌面贴图", action: #selector(handleRestoreLastPin), keyEquivalent: "")
        restorePinItem.target = self
        restorePinItem.isHidden = true
        menu.addItem(restorePinItem)
        self.restoreLastPinMenuItem = restorePinItem

        let closePinsItem = NSMenuItem(title: "关闭全部桌面贴图", action: #selector(handleCloseAllPins), keyEquivalent: "")
        closePinsItem.target = self
        closePinsItem.isHidden = true
        menu.addItem(closePinsItem)
        self.closeAllPinsMenuItem = closePinsItem

        let dismissAllItem = NSMenuItem(title: "关闭全部对话框", action: #selector(handleDismissAllCards), keyEquivalent: "d")
        dismissAllItem.keyEquivalentModifierMask = [.option]
        dismissAllItem.target = self
        menu.addItem(dismissAllItem)

        let ocrItem = NSMenuItem(title: "截图识别文字", action: #selector(handleCaptureOCR), keyEquivalent: "s")
        ocrItem.keyEquivalentModifierMask = [.option]
        ocrItem.target = self
        menu.addItem(ocrItem)

        let fullScreenItem = NSMenuItem(title: "切换自动识屏模式（⌘I）", action: #selector(handleCaptureFullScreen), keyEquivalent: "")
        fullScreenItem.target = self
        menu.addItem(fullScreenItem)

        menu.addItem(.separator())

        let companionItem = NSMenuItem(title: "隐藏桌面伴侣（Hiyori）", action: #selector(handleToggleCompanion), keyEquivalent: "")
        companionItem.target = self
        menu.addItem(companionItem)
        self.companionToggleMenuItem = companionItem

        let hatItem = NSMenuItem(title: "摘下圣诞帽", action: #selector(handleToggleSantaHat), keyEquivalent: "")
        hatItem.target = self
        menu.addItem(hatItem)
        self.santaHatMenuItem = hatItem

        let outfitParentItem = NSMenuItem(title: "换装（衣橱）", action: nil, keyEquivalent: "")
        let outfitSubmenu = NSMenu(title: "换装（衣橱）")
        for outfit in CompanionOutfit.allCases {
            let item = NSMenuItem(title: outfit.displayName, action: #selector(handleSelectOutfit(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = outfit.rawValue
            outfitSubmenu.addItem(item)
            outfitMenuItems[outfit] = item
        }
        outfitParentItem.submenu = outfitSubmenu
        menu.addItem(outfitParentItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        #if DEBUG
        let tunerItem = NSMenuItem(title: "调试：玻璃调参器…", action: #selector(handleOpenDebugTuner), keyEquivalent: "d")
        tunerItem.keyEquivalentModifierMask = [.option, .shift]
        tunerItem.target = self
        menu.addItem(tunerItem)
        #endif

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Vesper", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func handleOpenCard() {
        workspace.togglePrimaryFromHotkey()
    }

    @objc private func handleDismissAllCards() {
        screenCanvas.close()
        workspace.dismissAllCards()
    }

    @objc private func handleToggleScreenCanvas() {
        screenCanvas.toggle()
    }

    @objc private func handleSnipToPin() {
        screenCanvas.openDirectlyForSnip()
    }

    @objc private func handleRestoreLastPin() {
        screenCanvas.restoreLastClosedPin()
    }

    @objc private func handleCloseAllPins() {
        pinnedSnips.closeAllPins()
    }

    private func syncPinnedSnipsMenuItems(openCount: Int, closedCount: Int) {
        if let restoreItem = restoreLastPinMenuItem {
            restoreItem.isHidden = closedCount == 0
            restoreItem.title = closedCount > 1
                ? "恢复上次关闭的桌面贴图（可恢复 \(closedCount) 张）"
                : "恢复上次关闭的桌面贴图"
        }
        if let closeItem = closeAllPinsMenuItem {
            closeItem.isHidden = openCount == 0
            closeItem.title = "关闭全部桌面贴图（\(openCount) 张）"
        }
    }

    @objc private func handleCaptureOCR() {
        workspace.triggerOCRCapture()
    }

    @objc private func handleCaptureFullScreen() {
        workspace.triggerFullScreenCapture()
    }

    @objc private func handleOpenSettings() {
        openSettingsWindow()
    }

    @objc private func handleToggleCompanion() {
        companion.toggleVisibility()
        musicRhythmService.syncWithSettings()
        syncCompanionMenuTitle()
    }

    @objc private func handleToggleSantaHat() {
        let next: CompanionAccessory = settingsStore.settings.companionAccessory == .santaHat ? .none : .santaHat
        settingsStore.settings.companionAccessory = next
        companion.applyAccessory(next)
        syncSantaHatMenuTitle()
    }

    @objc private func handleSelectOutfit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let outfit = CompanionOutfit(rawValue: raw) else { return }
        settingsStore.settings.companionOutfit = outfit
        companion.applyOutfit(outfit, celebrate: true)
        syncOutfitMenuCheckmarks()
    }

    private func syncCompanionMenuTitle() {
        companionToggleMenuItem?.title = settingsStore.settings.companionEnabled
            ? "隐藏桌面伴侣（Hiyori）"
            : "显示桌面伴侣（Hiyori）"
    }

    private func syncSantaHatMenuTitle() {
        santaHatMenuItem?.title = settingsStore.settings.companionAccessory == .santaHat
            ? "摘下圣诞帽"
            : "戴上圣诞帽"
    }

    private func syncOutfitMenuCheckmarks() {
        let current = settingsStore.settings.companionOutfit
        for (outfit, item) in outfitMenuItems {
            item.state = (outfit == current) ? .on : .off
        }
    }

    #if DEBUG
    @objc private func handleOpenDebugTuner() {
        debugTuner?.toggle()
    }
    #endif

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        musicRhythmService.stop()
        externalAgentBridge.stop()
        AntigravityWarmSessionPool.shared.shutdownAll()
    }

    private func openSettingsWindow() {
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(
            settingsStore: settingsStore,
            companion: companion,
            affectiveEngine: affectiveEngine,
            voiceCoordinator: voiceCoordinator,
            musicRhythmService: musicRhythmService,
            onAppearanceChange: { [weak self] mode in
                self?.workspace.updateAppearance(mode)
                self?.whisperController.updateAppearance(mode)
                self?.screenCanvas.updateAppearance(mode)
            },
            onCompanionVisibilityChange: { [weak self] in
                self?.companion.syncWithSettings()
                self?.musicRhythmService.syncWithSettings()
                self?.syncCompanionMenuTitle()
                self?.syncSantaHatMenuTitle()
                self?.syncOutfitMenuCheckmarks()
            },
            onPreviewWhisper: { [weak self] in
                self?.previewWhisperFromSettings()
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Vesper 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
