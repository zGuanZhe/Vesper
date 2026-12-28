import AppKit
import Foundation
import OSLog
import VesperCore

/// Orchestrates flow-aware proactive companion whispers (startup greeting, wake return,
/// long-task completion, periodic calm revisit, and external Antigravity hook events).
@MainActor
final class CompanionProactiveCoordinator {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "whisper")

    private let settingsStore: SettingsStore
    private let companion: CompanionPetController
    private let affectiveEngine: AffectiveStateEngine
    private let ambientMonitor: AmbientContextMonitor
    private let whisperController: CompanionWhisperController
    private let isChatCardOpen: () -> Bool
    private let isVesperCLIStreaming: () -> Bool

    private var deferredWhisperWorkItem: DispatchWorkItem?

    init(
        settingsStore: SettingsStore,
        companion: CompanionPetController,
        affectiveEngine: AffectiveStateEngine,
        ambientMonitor: AmbientContextMonitor,
        whisperController: CompanionWhisperController,
        isChatCardOpen: @escaping () -> Bool,
        isVesperCLIStreaming: @escaping () -> Bool
    ) {
        self.settingsStore = settingsStore
        self.companion = companion
        self.affectiveEngine = affectiveEngine
        self.ambientMonitor = ambientMonitor
        self.whisperController = whisperController
        self.isChatCardOpen = isChatCardOpen
        self.isVesperCLIStreaming = isVesperCLIStreaming
    }

    func scheduleStartupGreetingIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.settingsStore.settings.companionEnabled,
                      self.settingsStore.settings.companionPersonaEnabled else { return }
                let context = self.ambientMonitor.currentFlowContext(isChatCardOpen: self.isChatCardOpen())
                let userName = AgySoulBridge.loadSnapshot()?.userName ?? "观"
                guard let whisper = self.affectiveEngine.evaluateStartupGreeting(
                    context: context,
                    proactivity: self.settingsStore.settings.companionProactivity,
                    userName: userName
                ) else {
                    Self.logger.info("startupGreeting skipped (proactivity=\(self.settingsStore.settings.companionProactivity.rawValue, privacy: .public), focusProtected=\(context.isFocusProtected))")
                    return
                }
                if context.isTypingRecently {
                    Self.logger.info("startupGreeting deferred for typing")
                    self.scheduleDeferredExternalWhisper(whisper, remainingRetries: 3)
                } else {
                    self.presentWhisper(whisper)
                    self.companion.applyAffectiveBaseline(self.affectiveEngine.live2DBaseline())
                }
            }
        }
    }

    func handleTurnCompleted(_ info: TurnCompletionInfo) {
        guard info.actionTag != "translate" else { return }
        affectiveEngine.recordConversationTurn(wasSubstantive: info.wasSubstantive)
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())

        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled else { return }

        let vesperIsFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        let isCardEffectivelyOpen = isChatCardOpen() && vesperIsFrontmost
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

    func handleWakeReturn(awaySeconds: TimeInterval) {
        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled else { return }
        let context = ambientMonitor.currentFlowContext(isChatCardOpen: isChatCardOpen())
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

    func handlePeriodicCalmTick() {
        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        guard settingsStore.settings.companionEnabled,
              settingsStore.settings.companionPersonaEnabled,
              settingsStore.settings.syncAgySoulCard else { return }

        let context = ambientMonitor.currentFlowContext(isChatCardOpen: isChatCardOpen())
        let soul = AgySoulBridge.loadSnapshot()
        if let whisper = affectiveEngine.evaluateMemoryRevisit(
            soulSnapshot: soul,
            context: context,
            proactivity: settingsStore.settings.companionProactivity
        ) {
            presentWhisper(whisper)
        }
    }

    func handleExternalAgentEvent(_ event: ExternalAgentEvent) {
        guard settingsStore.settings.companionEnabled else { return }
        let context = ambientMonitor.currentFlowContext(isChatCardOpen: isChatCardOpen())
        let reaction = affectiveEngine.evaluateExternalAgentEvent(
            event,
            frontmostBundleID: ambientMonitor.frontmostBundleID,
            isVesperStreamingCLI: isVesperCLIStreaming(),
            context: context,
            proactivity: settingsStore.settings.companionProactivity
        )

        companion.applyAffectiveBaseline(affectiveEngine.live2DBaseline())
        switch reaction {
        case .ignore:
            Self.logger.info("externalEvent \(event.kind.rawValue, privacy: .public) -> ignore")
        case .subtleMoodOnly(let mood):
            Self.logger.info("externalEvent \(event.kind.rawValue, privacy: .public) dur=\(event.durationSeconds ?? -1) fg=\(self.ambientMonitor.frontmostBundleID, privacy: .public) -> subtleMood(\(mood.rawValue, privacy: .public))")
            companion.triggerMood(mood, durationMs: 3600, isExplicit: false)
        case .whisper(let whisper):
            presentWhisper(whisper)
        case .deferForTyping(let whisper):
            Self.logger.info("externalEvent \(event.kind.rawValue, privacy: .public) -> deferForTyping")
            scheduleDeferredExternalWhisper(whisper, remainingRetries: 3)
        }
    }

    func previewWhisperFromSettings() {
        guard settingsStore.settings.companionEnabled else { return }
        let soul = settingsStore.settings.syncAgySoulCard ? AgySoulBridge.loadSnapshot() : nil
        let topic = AffectiveStateEngine.extractRecentMemoryTopic(from: soul)
        presentWhisper(affectiveEngine.makePreviewWhisper(topic: topic))
    }

    func activateExternalApp(bundleID: String) {
        guard !bundleID.isEmpty,
              let targetApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) else {
            return
        }
        targetApp.activate(options: [.activateAllWindows])
    }

    private func presentWhisper(_ whisper: CompanionWhisper) {
        deferredWhisperWorkItem?.cancel()
        deferredWhisperWorkItem = nil
        companion.triggerMood(whisper.mood, durationMs: Int(whisper.displayDuration * 1000))
        whisperController.show(whisper, above: companion.headAnchorFrame)
    }

    private func scheduleDeferredExternalWhisper(_ whisper: CompanionWhisper, remainingRetries: Int) {
        deferredWhisperWorkItem?.cancel()
        guard remainingRetries > 0 else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.settingsStore.settings.companionEnabled else { return }
                if let targetID = whisper.targetBundleID, targetID == self.ambientMonitor.frontmostBundleID {
                    return
                }
                let ctx = self.ambientMonitor.currentFlowContext(isChatCardOpen: self.isChatCardOpen())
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
}
