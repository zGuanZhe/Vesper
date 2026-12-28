import AppKit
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

    private lazy var proactiveCoordinator = CompanionProactiveCoordinator(
        settingsStore: settingsStore,
        companion: companion,
        affectiveEngine: affectiveEngine,
        ambientMonitor: ambientMonitor,
        whisperController: whisperController,
        isChatCardOpen: { [weak self] in self?.workspace.hasAnyVisibleCard ?? false },
        isVesperCLIStreaming: { [weak self] in
            self?.workspace.allControllers.contains {
                $0.coordinator.isStreaming && $0.coordinator.sessionBackend == .antigravity
            } ?? false
        }
    )

    private var statusMenuController: StatusBarMenuController?
    private var settingsWindow: NSWindow?
    #if DEBUG
    private var debugTuner: DebugGlassTunerController?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        wireWorkspace()
        wireCompanionAndAudio()
        wireCanvasAndSnips()
        wireHotkeys()
        setupStatusMenu()

        companion.syncWithSettings()
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        musicRhythmService.syncWithSettings()
        whisperController.updateAppearance(settingsStore.settings.appearance)
        statusMenuController?.syncAllStates()
        settingsStore.reconcileLaunchAtLogin()
        proactiveCoordinator.scheduleStartupGreetingIfNeeded()
        ScreenOCRService.shared.warmUpIfStale()
        MoonDigestBridge.warmUpHubIfInstalled()
        if settingsStore.settings.antigravityUseLeanCUAgent {
            AntigravityComputerUseProfile.ensureInstalled()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        musicRhythmService.stop()
        externalAgentBridge.stop()
        AntigravityWarmSessionPool.shared.shutdownAll()
    }

    // MARK: - Subsystem Wiring

    private func wireWorkspace() {
        workspace.companionHeadAnchorProvider = { [weak self] in
            self?.companion.headAnchorFrame
        }
        workspace.onCompanionEvent = { [weak self] event in
            self?.handleCompanionEvent(event)
        }
        workspace.onWorkspaceAction = { [weak self] action in
            self?.handleWorkspaceAction(action)
        }
    }

    private func handleCompanionEvent(_ event: CompanionSessionEvent) {
        switch event {
        case .streamingChanged(let streaming):
            companion.setStreaming(streaming)
        case .assistantDelta(let delta):
            companion.handleAssistantDelta(delta)
        case .mood(let mood):
            companion.triggerMood(mood)
            affectiveEngine.recordMood(mood)
            companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        case .nudge(let kind):
            companion.nudge(kind)
        case .assistantFinished:
            companion.nudge("finish")
        case .turnCompleted(let info):
            proactiveCoordinator.handleTurnCompleted(info)
        case .speechTurnBegan(let actionTag):
            voiceCoordinator.beginAssistantTurn(actionTag: actionTag)
        case .speechDelta(let delta, let actionTag):
            voiceCoordinator.pushAssistantDelta(delta, actionTag: actionTag)
        case .speechTurnFinished(let actionTag):
            voiceCoordinator.finishAssistantTurn(actionTag: actionTag)
        case .bargeIn:
            voiceCoordinator.stopImmediately()
        }
    }

    private func handleWorkspaceAction(_ action: WorkspaceAction) {
        switch action {
        case .openSettings:
            openSettingsWindow()
        case .cardVisibilityChanged(let isOpen):
            companion.setChatVisible(isOpen)
            if isOpen {
                whisperController.dismiss(animated: true)
            }
        case .toggleScreenCanvas:
            hideEmptyPrimaryIfNeeded()
            screenCanvas.toggle()
        case .snipToPin:
            hideEmptyPrimaryIfNeeded()
            screenCanvas.openDirectlyForSnip()
        }
    }

    private func hideEmptyPrimaryIfNeeded() {
        let primary = workspace.primaryController
        if primary.isVisible && !primary.coordinator.hasActiveContent && !primary.coordinator.isStreaming {
            primary.hide()
        }
    }

    private func wireCompanionAndAudio() {
        voiceCoordinator.onAudioLipSync = { [weak self] openY, formDelta in
            self?.companion.setAudioLipSync(openY: openY, formDelta: formDelta)
        }
        musicRhythmService.onRhythmFrame = { [weak self] frame, intensity in
            self?.companion.setMusicRhythm(frame, intensity: intensity)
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
            self?.workspace.openPrimaryFromWhisper(followUpHint: whisper.followUpHint)
        }
        whisperController.onJumpToExternalApp = { [weak self] bundleID in
            self?.proactiveCoordinator.activateExternalApp(bundleID: bundleID)
        }
        whisperController.onVisibilityChanged = { [weak self] visible in
            self?.companion.setWhisperVisible(visible)
        }
        ambientMonitor.onWakeReturn = { [weak self] awaySeconds in
            self?.proactiveCoordinator.handleWakeReturn(awaySeconds: awaySeconds)
        }
        ambientMonitor.onPeriodicCalmTick = { [weak self] in
            self?.proactiveCoordinator.handlePeriodicCalmTick()
        }
        externalAgentBridge.onEvent = { [weak self] event in
            self?.proactiveCoordinator.handleExternalAgentEvent(event)
        }
        externalAgentBridge.start()
    }

    private func wireCanvasAndSnips() {
        screenCanvas.onAskHiyoriWithImage = { [weak self] image in
            self?.workspace.openPrimaryWithAnnotatedImage(image)
        }
        pinnedSnips.onAskHiyoriWithImage = { [weak self] image in
            self?.workspace.openPrimaryWithAnnotatedImage(image)
        }
        pinnedSnips.onStateChanged = { [weak self] openCount, closedCount in
            self?.statusMenuController?.syncPinnedSnipsMenuItems(openCount: openCount, closedCount: closedCount)
            self?.screenCanvas.syncPinHistoryState()
        }
        screenCanvas.onVisibilityChanged = { [weak self] isOpen in
            if isOpen {
                self?.whisperController.dismiss(animated: true)
            }
        }

        #if DEBUG
        debugTuner = DebugGlassTunerController { [weak self] mockState in
            self?.workspace.applyMockState(mockState)
        }
        #endif
    }

    private func wireHotkeys() {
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
        #if DEBUG
        hotkeys.onToggleDebugTuner = { [weak self] in
            self?.debugTuner?.toggle()
        }
        #endif
        hotkeys.register()
    }

    private func setupStatusMenu() {
        let controller = StatusBarMenuController(
            settingsStore: settingsStore,
            actions: .init(
                openCard: { [weak self] in self?.workspace.togglePrimaryFromHotkey() },
                toggleScreenCanvas: { [weak self] in self?.screenCanvas.toggle() },
                snipToPin: { [weak self] in self?.screenCanvas.openDirectlyForSnip() },
                restoreLastPin: { [weak self] in self?.screenCanvas.restoreLastClosedPin() },
                closeAllPins: { [weak self] in self?.pinnedSnips.closeAllPins() },
                dismissAllCards: { [weak self] in
                    self?.screenCanvas.close()
                    self?.workspace.dismissAllCards()
                },
                captureOCR: { [weak self] in self?.workspace.triggerOCRCapture() },
                toggleAutoScreen: { [weak self] in self?.workspace.triggerFullScreenCapture() },
                toggleCompanion: { [weak self] in
                    self?.companion.toggleVisibility()
                    self?.musicRhythmService.syncWithSettings()
                    self?.statusMenuController?.syncAllStates()
                },
                toggleSantaHat: { [weak self] in
                    guard let self else { return }
                    let next: CompanionAccessory = self.settingsStore.settings.companionAccessory == .santaHat ? .none : .santaHat
                    self.settingsStore.settings.companionAccessory = next
                    self.companion.applyAccessory(next)
                    self.statusMenuController?.syncAllStates()
                },
                selectOutfit: { [weak self] outfit in
                    guard let self else { return }
                    self.settingsStore.settings.companionOutfit = outfit
                    self.companion.applyOutfit(outfit, celebrate: true)
                    self.statusMenuController?.syncAllStates()
                },
                openSettings: { [weak self] in self?.openSettingsWindow() },
                openDebugTuner: { [weak self] in
                    #if DEBUG
                    self?.debugTuner?.toggle()
                    #endif
                },
                quit: { NSApp.terminate(nil) }
            )
        )
        controller.installMenus()
        self.statusMenuController = controller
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
                self?.statusMenuController?.syncAllStates()
            },
            onPreviewWhisper: { [weak self] in
                self?.proactiveCoordinator.previewWhisperFromSettings()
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
