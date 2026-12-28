import AppKit
import ApplicationServices
import Foundation
import VesperCore

/// Coordinates the primary Vesper card window plus any number of simultaneous side-by-side branch windows
/// with smooth non-overlapping horizontal reflow and squeezing.
@MainActor
final class CardWorkspaceManager {
    let settingsStore: SettingsStore
    let sessionStore: any SessionStoreProtocol
    let primaryController: CardPanelController

    private var branchControllers: [UUID: CardPanelController] = [:]
    private var orderedWindowIDs: [UUID] = []
    private weak var lastActiveController: CardPanelController?
    private let selectionService = SelectionCaptureService()
    private var hotkeyOpenGeneration: UInt64 = 0

    var onOpenSettings: (() -> Void)? {
        didSet {
            primaryController.onOpenSettings = onOpenSettings
            for branch in branchControllers.values {
                branch.onOpenSettings = onOpenSettings
            }
        }
    }
    var companionHeadAnchorProvider: (() -> NSRect?)?
    var onCompanionStreamingChanged: ((Bool) -> Void)?
    var onCompanionSpeechDelta: ((String) -> Void)?
    var onCompanionMood: ((CompanionMood) -> Void)?
    var onCompanionNudge: ((String) -> Void)?
    var onTurnCompleted: ((TurnCompletionInfo) -> Void)?
    var onSpeechTurnBegan: ((String?) -> Void)?
    var onSpeechDelta: ((String, String?) -> Void)?
    var onSpeechTurnFinished: ((String?) -> Void)?
    var onBargeIn: (() -> Void)?
    var onCardVisibilityChanged: ((Bool) -> Void)?
    var onRequestToggleScreenCanvas: (() -> Void)?
    var onRequestSnipToPin: (() -> Void)?

    init(
        settingsStore: SettingsStore = .shared,
        sessionStore: any SessionStoreProtocol = LocalFileSessionStore(capacity: 30)
    ) {
        self.settingsStore = settingsStore
        self.sessionStore = sessionStore
        let primaryCoordinator = CardSessionCoordinator(
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )
        self.primaryController = CardPanelController(coordinator: primaryCoordinator, isBranch: false)
        self.orderedWindowIDs = [primaryCoordinator.windowID]
        self.lastActiveController = primaryController

        wireController(primaryController)

        selectionService.isEnabled = { [weak self] in
            guard let self else { return false }
            return self.hasAnyVisibleCard && self.settingsStore.settings.autoCaptureSelectionWhileOpen
        }

        GlassTuningConfig.shared.onChange = { [weak self] in
            guard let self else { return }
            for controller in self.allControllers {
                controller.applyGlassTuning()
            }
        }
    }

    var allControllers: [CardPanelController] {
        [primaryController] + Array(branchControllers.values)
    }

    var hasAnyVisibleCard: Bool {
        allControllers.contains { $0.isVisible }
    }

    func togglePrimaryFromHotkey() {
        hotkeyOpenGeneration &+= 1
        let gen = hotkeyOpenGeneration
        let companionAnchor = companionHeadAnchorProvider?()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isExternalFrontApp = (frontApp != nil && frontApp?.bundleIdentifier != Bundle.main.bundleIdentifier)

        if isExternalFrontApp, let frontApp {
            let summary = Self.describeExternalApp(frontApp)
            primaryController.coordinator.updateExternalFrontmostContext(summary)
        }

        guard isExternalFrontApp else {
            presentPrimaryFromHotkey(companionAnchor: companionAnchor, initialContext: nil)
            return
        }

        // Capture the external app's selection BEFORE opening/focusing Vesper so AX and
        // evidence-gated copy fallback still target the user's selected text.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let captured = await self.selectionService.captureCurrentSelection(from: frontApp)
            guard self.hotkeyOpenGeneration == gen else { return }
            self.presentPrimaryFromHotkey(companionAnchor: companionAnchor, initialContext: captured)
        }
    }

    private func presentPrimaryFromHotkey(companionAnchor: NSRect?, initialContext: CapturedContext?) {
        primaryController.startNewConversationFromHotkey(
            preferredCompanionFrame: companionAnchor,
            initialContext: initialContext
        )
        if primaryController.isVisible {
            onCompanionNudge?("attentive")
            ensureInRibbon(primaryController.coordinator.windowID)
            if visibleOrderedControllers.count <= 1 {
                primaryController.setSqueezedWidth(nil)
            }
        }
        syncSelectionMonitor()
    }

    /// Smoothly reveals or focuses the primary chat card when the user clicks Hiyori's whisper bubble.
    func openPrimaryFromWhisper(followUpHint: String? = nil) {
        let companionAnchor = companionHeadAnchorProvider?()
        if !primaryController.isVisible {
            primaryController.startNewConversationFromHotkey(preferredCompanionFrame: companionAnchor)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            primaryController.restoreAfterCapture(focus: true)
        }
        if let hint = followUpHint, !hint.isEmpty, primaryController.coordinator.composerText.isEmpty {
            primaryController.coordinator.composerText = hint
        }
        if primaryController.isVisible {
            onCompanionNudge?("attentive")
            ensureInRibbon(primaryController.coordinator.windowID)
            if visibleOrderedControllers.count <= 1 {
                primaryController.setSqueezedWidth(nil)
            }
        }
        syncSelectionMonitor()
    }

    /// Opens Hiyori's primary card right above her head with an annotated screen-canvas capture attached.
    func openPrimaryWithAnnotatedImage(_ image: ImageAttachment) {
        let companionAnchor = companionHeadAnchorProvider?()
        if !primaryController.isVisible {
            primaryController.startNewConversationFromHotkey(preferredCompanionFrame: companionAnchor)
        } else {
            primaryController.restoreAfterCapture(focus: true)
        }
        primaryController.coordinator.pendingImage = image
        primaryController.coordinator.errorMessage = nil
        if primaryController.isVisible {
            onCompanionNudge?("attentive")
            ensureInRibbon(primaryController.coordinator.windowID)
            if visibleOrderedControllers.count <= 1 {
                primaryController.setSqueezedWidth(nil)
            }
        }
        primaryController.focusComposer()
        syncSelectionMonitor()
    }

    func dismissAllCards() {
        onBargeIn?()
        let visible = allControllers.filter { $0.isVisible }
        guard !visible.isEmpty else { return }
        for controller in visible {
            controller.coordinator.stopVoiceDictationIfActive()
            if controller.coordinator.isComputerUseExecuting {
                controller.coordinator.stopStreaming()
            }
            controller.hide()
        }
        onCardVisibilityChanged?(false)
        selectionService.stop()
    }

    private static func describeExternalApp(_ app: NSRunningApplication) -> String? {
        let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty || !bundleID.isEmpty else { return nil }

        var parts: [String] = []
        if !name.isEmpty && !bundleID.isEmpty {
            parts.append("\(name) (\(bundleID))")
        } else {
            parts.append(!name.isEmpty ? name : bundleID)
        }

        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var focusedWindow: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
               let winRef = focusedWindow {
                var titleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(winRef as! AXUIElement, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = (titleRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty {
                    let clipped = title.count > 64 ? String(title.prefix(63)) + "…" : title
                    parts.append("窗口: \(clipped)")
                }
            }
        }
        return parts.joined(separator: " · ")
    }

    func companionDidMove(to frame: NSRect) {
        guard visibleOrderedControllers.count <= 1 else { return }
        primaryController.followCompanionMove(companionFrame: frame)
    }

    func triggerOCRCapture() {
        let companionAnchor = companionHeadAnchorProvider?()
        primaryController.triggerOCRCapture(preferredCompanionFrame: companionAnchor) { [weak self] in
            guard let self else { return }
            if self.primaryController.isVisible {
                self.ensureInRibbon(self.primaryController.coordinator.windowID)
            }
            self.syncSelectionMonitor()
        }
    }

    func triggerFullScreenCapture(for targetController: CardPanelController? = nil) {
        // Persistent live-screen mode: toggle ON/OFF so every outgoing message attaches the current screen.
        let target = targetController
            ?? (lastActiveController?.isVisible == true ? lastActiveController : nil)
            ?? primaryController
        target.coordinator.toggleAutoScreenCapture()
        if target.coordinator.isAutoScreenCaptureEnabled && !target.isVisible {
            togglePrimaryFromHotkey()
        }
    }

    private func captureScreenForOutgoingTurn(for target: CardPanelController) async -> ImageAttachment? {
        guard !target.coordinator.isCapturingFullScreen else { return nil }
        let visibleBefore = allControllers.filter { $0.isVisible }
        let captureScreen = target.isVisible
            ? target.currentScreen
            : NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main

        target.coordinator.isCapturingFullScreen = true
        for controller in visibleBefore {
            controller.hideTemporarilyForCapture()
        }

        defer {
            target.coordinator.isCapturingFullScreen = false
        }

        // Allow WindowServer to flush hidden cards before capturing the screen underneath.
        try? await Task.sleep(for: .milliseconds(95))

        let attachment: ImageAttachment?
        do {
            attachment = try await ScreenOCRService.shared.captureFullScreen(on: captureScreen)
        } catch {
            attachment = nil
            target.coordinator.errorMessage = "自动识屏失败：\(error.localizedDescription)"
        }

        for controller in visibleBefore where controller !== target {
            controller.restoreAfterCapture(focus: false)
        }
        if visibleBefore.contains(where: { $0 === target }) {
            target.restoreAfterCapture(focus: true)
        }
        if attachment == nil && target.coordinator.errorMessage == nil {
            target.coordinator.errorMessage = "未能捕获当前屏幕，请检查录屏权限。"
        }
        return attachment
    }

    func updateAppearance(_ mode: AppearanceMode) {
        for controller in allControllers {
            controller.updateAppearance(mode)
        }
    }

    #if DEBUG
    func applyMockState(_ state: MockCardState) {
        primaryController.coordinator.applyMockState(state)
        if !primaryController.isVisible {
            primaryController.show(focusComposer: false)
            ensureInRibbon(primaryController.coordinator.windowID)
        }
        syncSelectionMonitor()
    }
    #endif

    // MARK: - Recursive Multi-Window Branching & Fluid Ribbon Reflow

    private func spawnBranch(from parent: CardPanelController, request: BranchLaunchRequest) {
        let branchCoordinator = CardSessionCoordinator(
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )
        let branchController = CardPanelController(coordinator: branchCoordinator, isBranch: true)
        branchController.onOpenSettings = onOpenSettings
        wireController(branchController)

        let branchID = branchCoordinator.windowID
        let parentID = parent.coordinator.windowID
        branchControllers[branchID] = branchController

        ensureInRibbon(parentID)
        if let parentIndex = orderedWindowIDs.firstIndex(of: parentID) {
            orderedWindowIDs.insert(branchID, at: parentIndex + 1)
        } else {
            orderedWindowIDs.append(branchID)
        }

        branchCoordinator.bootstrapAsBranch(from: request)

        let parentFrame = parent.currentFrame ?? NSRect(x: 200, y: 260, width: GlassTokens.expandedWidth, height: 280)
        let initialBranchHeight: CGFloat = 152
        reflowRibbon(anchorController: parent, newlySpawned: (branchController, initialBranchHeight), parentStartFrame: parentFrame)

        lastActiveController = branchController
        syncSelectionMonitor()
    }

    private func reflowRibbon(
        anchorController: CardPanelController,
        newlySpawned: (controller: CardPanelController, initialHeight: CGFloat)? = nil,
        parentStartFrame: NSRect? = nil
    ) {
        let activeControllers = visibleOrderedControllers(including: newlySpawned?.controller)
        guard !activeControllers.isEmpty else { return }

        // If only a single card remains, gently release any prior squeeze width override.
        if activeControllers.count == 1, let sole = activeControllers.first, newlySpawned == nil {
            sole.setSqueezedWidth(nil)
            if let frame = sole.currentFrame, abs(frame.width - sole.idealWidth) > 1.0 {
                let relaxed = NSRect(x: frame.origin.x, y: frame.origin.y, width: sole.idealWidth, height: frame.height)
                sole.animateToFrame(relaxed, duration: GlassTokens.reflowDuration)
            }
            return
        }

        let anchorFrame = parentStartFrame
            ?? anchorController.currentFrame
            ?? NSRect(x: 200, y: 260, width: anchorController.idealWidth, height: 260)
        let center = CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let specs: [RibbonItemSpec] = activeControllers.map { controller in
            let height: CGFloat
            if let newlySpawned, newlySpawned.controller === controller {
                height = newlySpawned.initialHeight
            } else {
                height = controller.currentHeight
            }
            return RibbonItemSpec(
                id: controller.coordinator.windowID,
                idealWidth: Double(controller.idealWidth),
                minWidth: Double(GlassTokens.minSqueezedWidth),
                height: Double(height)
            )
        }

        let anchorIndex = activeControllers.firstIndex(where: { $0 === anchorController }) ?? 0
        let slots = RibbonLayoutSolver.solve(
            items: specs,
            anchorIndex: anchorIndex,
            anchorMinX: Double(anchorFrame.origin.x),
            anchorTopY: Double(anchorFrame.maxY),
            visibleMinX: Double(visible.minX),
            visibleMaxX: Double(visible.maxX),
            visibleMinY: Double(visible.minY),
            visibleMaxY: Double(visible.maxY),
            margin: Double(GlassTokens.screenMargin),
            gap: Double(GlassTokens.windowGap)
        )

        let slotByID = Dictionary(uniqueKeysWithValues: slots.map { ($0.id, $0) })

        for controller in activeControllers {
            guard let slot = slotByID[controller.coordinator.windowID] else { continue }
            let targetFrame = NSRect(x: slot.x, y: slot.y, width: slot.width, height: slot.height)

            if let newlySpawned, newlySpawned.controller === controller {
                // Emerge smoothly from the parent card's side edge into its target slot.
                let slideStart = CGPoint(x: targetFrame.origin.x - 18, y: targetFrame.origin.y)
                controller.showSlidingFrom(startOrigin: slideStart, targetFrame: targetFrame, focusComposer: true)
            } else {
                controller.animateToFrame(targetFrame, duration: GlassTokens.reflowDuration)
            }
        }
    }

    private var visibleOrderedControllers: [CardPanelController] {
        visibleOrderedControllers(including: nil)
    }

    private func visibleOrderedControllers(including extra: CardPanelController?) -> [CardPanelController] {
        var result: [CardPanelController] = []
        for id in orderedWindowIDs {
            if let controller = controller(for: id), controller.isVisible || controller === extra {
                result.append(controller)
            }
        }
        return result
    }

    private func controller(for id: UUID) -> CardPanelController? {
        if primaryController.coordinator.windowID == id {
            return primaryController
        }
        return branchControllers[id]
    }

    private func ensureInRibbon(_ id: UUID) {
        if !orderedWindowIDs.contains(id) {
            orderedWindowIDs.append(id)
        }
    }

    // MARK: - Wiring & Selection Monitor

    private func wireController(_ controller: CardPanelController) {
        controller.onDidBecomeKey = { [weak self, weak controller] in
            self?.lastActiveController = controller
        }
        controller.onWidthModeChanged = { [weak self, weak controller] in
            guard let self, let controller else { return }
            if self.visibleOrderedControllers.count > 1 {
                self.reflowRibbon(anchorController: controller)
            }
        }
        controller.onDidHide = { [weak self, weak controller] in
            guard let self, let controller else { return }
            let closedID = controller.coordinator.windowID
            if controller.isBranch {
                self.branchControllers.removeValue(forKey: closedID)
                self.orderedWindowIDs.removeAll { $0 == closedID }
                if self.lastActiveController === controller {
                    self.lastActiveController = self.primaryController
                }
            }
            if let anchor = self.visibleOrderedControllers.first {
                self.reflowRibbon(anchorController: anchor)
            }
            self.syncSelectionMonitor()
        }
        controller.coordinator.onRequestBranch = { [weak self, weak controller] request in
            guard let self, let controller else { return }
            self.spawnBranch(from: controller, request: request)
        }
        controller.onRequestCaptureFullScreen = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.triggerFullScreenCapture(for: controller)
        }
        controller.onRequestToggleScreenCanvas = { [weak self] in
            self?.onRequestToggleScreenCanvas?()
        }
        controller.onRequestSnipToPin = { [weak self] in
            self?.onRequestSnipToPin?()
        }
        controller.coordinator.onRequestCaptureScreenForSend = { [weak self, weak controller] in
            guard let self, let controller else { return nil }
            return await self.captureScreenForOutgoingTurn(for: controller)
        }
        controller.coordinator.onStreamingStateChanged = { [weak self] _ in
            guard let self else { return }
            let anyStreaming = self.allControllers.contains { $0.coordinator.isStreaming }
            self.onCompanionStreamingChanged?(anyStreaming)
        }
        controller.coordinator.onAssistantDelta = { [weak self] delta in
            self?.onCompanionSpeechDelta?(delta)
        }
        controller.coordinator.onCompanionMood = { [weak self] mood in
            self?.onCompanionMood?(mood)
        }
        controller.coordinator.onAssistantFinished = { [weak self] in
            self?.onCompanionNudge?("finish")
        }
        controller.coordinator.onTurnCompleted = { [weak self] info in
            self?.onTurnCompleted?(info)
        }
        controller.coordinator.onSpeechTurnBegan = { [weak self] actionTag in
            self?.onSpeechTurnBegan?(actionTag)
        }
        controller.coordinator.onSpeechDelta = { [weak self] delta, actionTag in
            self?.onSpeechDelta?(delta, actionTag)
        }
        controller.coordinator.onSpeechTurnFinished = { [weak self] actionTag in
            self?.onSpeechTurnFinished?(actionTag)
        }
        controller.coordinator.onBargeIn = { [weak self] in
            self?.onBargeIn?()
        }
    }

    private func syncSelectionMonitor() {
        let visible = hasAnyVisibleCard
        onCardVisibilityChanged?(visible)
        if visible {
            selectionService.start { [weak self] captured in
                guard let self else { return }
                let target: CardPanelController
                if let active = self.lastActiveController, active.isVisible {
                    target = active
                } else if self.primaryController.isVisible {
                    target = self.primaryController
                } else if let anyVisible = self.branchControllers.values.first(where: { $0.isVisible }) {
                    target = anyVisible
                } else {
                    return
                }
                target.receiveExternalSelection(captured)
            }
        } else {
            selectionService.stop()
        }
    }
}
