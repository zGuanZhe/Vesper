import AppKit
import SwiftUI
import VesperCore

@MainActor
final class CardPanelController {
    let coordinator: CardSessionCoordinator
    let isBranch: Bool

    private let ownSelectionReader = OwnWindowSelectionReader()
    private var panel: GlassCardPanel?
    private var lastDesiredHeight: CGFloat = GlassTokens.minPanelHeight
    private var squeezedWidthOverride: CGFloat?
    private var growsUpwardAnchor: Bool = false
    private var isCompanionDocked: Bool = false
    private var isDismissing: Bool = false
    private var hideGeneration: UInt64 = 0
    private var selectionProbeTask: Task<Void, Never>?
    private nonisolated(unsafe) var reduceTransparencyObserver: NSObjectProtocol?
    private nonisolated(unsafe) var keyWindowObserver: NSObjectProtocol?
    private nonisolated(unsafe) var resignKeyWindowObserver: NSObjectProtocol?

    var onOpenSettings: (() -> Void)?
    var onDidBecomeKey: (() -> Void)?
    var onDidHide: (() -> Void)?
    var onWidthModeChanged: (() -> Void)?
    var onRequestCaptureFullScreen: (() -> Void)?
    var onRequestToggleScreenCanvas: (() -> Void)?
    var onRequestSnipToPin: (() -> Void)?

    init(coordinator: CardSessionCoordinator, isBranch: Bool = false) {
        self.coordinator = coordinator
        self.isBranch = isBranch

        coordinator.onRequestDismiss = { [weak self] in
            self?.hide()
        }
        coordinator.onRequestFocusComposer = { [weak self] in
            self?.focusComposer()
        }
        coordinator.onRequestOpenSettings = { [weak self] in
            self?.onOpenSettings?()
        }
        coordinator.onPinChanged = { [weak self] pinned in
            self?.panel?.level = pinned ? .statusBar : .floating
        }
        coordinator.onRequestCaptureFullScreen = { [weak self] in
            self?.onRequestCaptureFullScreen?()
        }
        coordinator.onRequestToggleScreenCanvas = { [weak self] in
            self?.onRequestToggleScreenCanvas?()
        }
        coordinator.onRequestSnipToPin = { [weak self] in
            self?.onRequestSnipToPin?()
        }

        reduceTransparencyObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncAccessibilitySurface()
            }
        }
    }

    deinit {
        if let reduceTransparencyObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(reduceTransparencyObserver)
        }
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
        }
        if let resignKeyWindowObserver {
            NotificationCenter.default.removeObserver(resignKeyWindowObserver)
        }
    }

    var isVisible: Bool {
        guard let panel else { return false }
        return panel.isVisible && !isDismissing
    }

    var isKeyWindow: Bool {
        panel?.isKeyWindow ?? false
    }

    var currentFrame: NSRect? {
        panel?.frame
    }

    var currentHeight: CGFloat {
        panel?.frame.height ?? lastDesiredHeight
    }

    var currentScreen: NSScreen? {
        guard let frame = panel?.frame else {
            return NSScreen.main ?? NSScreen.screens.first
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screenContaining(point: center) ?? NSScreen.main ?? NSScreen.screens.first
    }

    func hideTemporarilyForCapture() {
        panel?.orderOut(nil)
    }

    func restoreAfterCapture(focus: Bool) {
        guard let panel else { return }
        panel.makeKeyAndOrderFront(nil)
        if focus {
            focusComposer()
        }
    }

    var idealWidth: CGFloat {
        if isBranch {
            return GlassTokens.branchWidth
        }
        switch coordinator.phase {
        case .streaming, .conversing:
            return GlassTokens.expandedWidth
        default:
            return GlassTokens.compactWidth
        }
    }

    func setSqueezedWidth(_ width: CGFloat?) {
        squeezedWidthOverride = width
    }

    func animateToFrame(_ targetFrame: NSRect, duration: TimeInterval = GlassTokens.reflowDuration) {
        guard let panel, panel.isVisible else { return }
        squeezedWidthOverride = abs(targetFrame.width - idealWidth) > 1.0 ? targetFrame.width : nil
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion || duration <= 0 {
            panel.setFrame(targetFrame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    func showSlidingFrom(startOrigin: CGPoint, targetFrame: NSRect, focusComposer shouldFocus: Bool = true) {
        let panel = ensurePanel()
        panel.updateAppearance(coordinator.settingsStore.settings.appearance)
        syncAccessibilitySurface()
        lastDesiredHeight = targetFrame.height
        squeezedWidthOverride = abs(targetFrame.width - idealWidth) > 1.0 ? targetFrame.width : nil

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let startFrame = NSRect(
            origin: reduceMotion ? targetFrame.origin : startOrigin,
            size: targetFrame.size
        )
        panel.setFrame(startFrame, display: false)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.08 : GlassTokens.reflowDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(targetFrame, display: true)
        }

        if shouldFocus {
            focusComposer()
        }
    }

    func applyGlassTuning() {
        panel?.applyTuning()
    }

    func receiveExternalSelection(_ captured: CapturedContext) {
        coordinator.receiveExternalSelection(captured)
        resizePanelToFit(height: lastDesiredHeight, animated: true)
    }

    /// ⌥A always initiates a fresh conversation directly above the companion's head
    /// (saving the previous one for ⌘Z restore). When `initialContext` is captured from the
    /// previously frontmost app, it is attached immediately instead of hiding an empty card.
    func startNewConversationFromHotkey(
        preferredCompanionFrame: NSRect? = nil,
        initialContext: CapturedContext? = nil
    ) {
        if let panel, panel.isVisible, !isDismissing {
            if initialContext == nil && !coordinator.hasActiveContent && !coordinator.isStreaming {
                if panel.isKeyWindow {
                    hide()
                } else {
                    if let preferredCompanionFrame {
                        repositionAbove(companionFrame: preferredCompanionFrame, animated: true)
                    }
                    panel.makeKeyAndOrderFront(nil)
                    panel.setFocusedAppearance(true, animated: true)
                    focusComposer()
                }
                return
            }
            coordinator.startNewConversation()
            if let initialContext {
                coordinator.receiveExternalSelection(initialContext)
            }
            if let preferredCompanionFrame {
                repositionAbove(companionFrame: preferredCompanionFrame, animated: true)
                panel.makeKeyAndOrderFront(nil)
                panel.setFocusedAppearance(true, animated: true)
                focusComposer()
            } else {
                panel.makeKeyAndOrderFront(nil)
                panel.setFocusedAppearance(true, animated: true)
                focusComposer()
                resizePanelToFit(height: lastDesiredHeight, animated: true)
            }
            return
        }

        coordinator.startNewConversation(focusComposer: false)
        if let initialContext {
            coordinator.receiveExternalSelection(initialContext)
        }
        if let preferredCompanionFrame {
            showAbove(companionFrame: preferredCompanionFrame, focusComposer: true)
        } else {
            show(near: NSEvent.mouseLocation, focusComposer: true)
        }
        if initialContext != nil {
            resizePanelToFit(height: lastDesiredHeight, animated: true)
        }
    }

    func showAbove(companionFrame: NSRect, focusComposer shouldFocus: Bool = true) {
        let panel = ensurePanel()
        coordinator.prepareForOpen()
        panel.updateAppearance(coordinator.settingsStore.settings.appearance)
        syncAccessibilitySurface()

        let targetWidth = preferredWidth
        let targetHeight = min(max(lastDesiredHeight, GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        let size = CGSize(width: targetWidth, height: targetHeight)
        let center = CGPoint(x: companionFrame.midX, y: companionFrame.midY)
        let visible = (screenContaining(point: center) ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let placement = CompanionAnchorLayout.placedOriginAbove(
            companionFrame: companionFrame,
            cardSize: size,
            visibleFrame: visible,
            gap: 6,
            margin: GlassTokens.screenMargin
        )
        growsUpwardAnchor = placement.growsUpward
        isCompanionDocked = true

        presentPanel(
            panel,
            origin: placement.origin,
            size: size,
            focusComposer: shouldFocus
        )
    }

    func followCompanionMove(companionFrame: NSRect) {
        guard isCompanionDocked, let panel, panel.isVisible else { return }
        repositionAbove(companionFrame: companionFrame, animated: false)
    }

    private func repositionAbove(companionFrame: NSRect, animated: Bool) {
        guard let panel else { return }
        let targetWidth = preferredWidth
        let targetHeight = min(max(lastDesiredHeight, GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        let size = CGSize(width: targetWidth, height: targetHeight)
        let center = CGPoint(x: companionFrame.midX, y: companionFrame.midY)
        let visible = (screenContaining(point: center) ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let placement = CompanionAnchorLayout.placedOriginAbove(
            companionFrame: companionFrame,
            cardSize: size,
            visibleFrame: visible,
            gap: 6,
            margin: GlassTokens.screenMargin
        )
        growsUpwardAnchor = placement.growsUpward
        isCompanionDocked = true
        let target = NSRect(origin: placement.origin, size: size)
        if animated {
            animateToFrame(target, duration: 0.16)
        } else {
            panel.setFrame(target, display: true)
        }
    }

    func toggleFromHotkey() {
        startNewConversationFromHotkey()
    }

    func show(near anchorPoint: CGPoint? = nil, focusComposer shouldFocus: Bool = true) {
        growsUpwardAnchor = false
        isCompanionDocked = false
        let panel = ensurePanel()
        coordinator.prepareForOpen()
        panel.updateAppearance(coordinator.settingsStore.settings.appearance)
        syncAccessibilitySurface()

        let targetWidth = preferredWidth
        let targetHeight = min(max(lastDesiredHeight, GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        let origin = placedOrigin(
            anchor: anchorPoint ?? NSEvent.mouseLocation,
            size: CGSize(width: targetWidth, height: targetHeight)
        )

        presentPanel(
            panel,
            origin: origin,
            size: CGSize(width: targetWidth, height: targetHeight),
            focusComposer: shouldFocus
        )
    }

    func showAtOrigin(_ origin: CGPoint, initialSize: CGSize, focusComposer shouldFocus: Bool = true) {
        let panel = ensurePanel()
        panel.updateAppearance(coordinator.settingsStore.settings.appearance)
        syncAccessibilitySurface()
        lastDesiredHeight = initialSize.height
        presentPanel(panel, origin: origin, size: initialSize, focusComposer: shouldFocus)
    }

    func hide() {
        guard let panel, panel.isVisible, !isDismissing else {
            if panel?.isVisible != true {
                onDidHide?()
            }
            return
        }
        selectionProbeTask?.cancel()
        isDismissing = true
        let wasCompanionDocked = isCompanionDocked
        growsUpwardAnchor = false
        isCompanionDocked = false
        if isBranch {
            coordinator.cancelAndCleanupForClose()
        } else {
            coordinator.markHidden()
        }

        coordinator.isWindowFocused = false
        coordinator.isContentRevealed = false
        hideGeneration &+= 1
        let expectedGen = hideGeneration

        let origin: LiquidUnfoldOrigin
        if isBranch {
            origin = .fromLeftEdge
        } else if wasCompanionDocked {
            origin = .aboveCompanion
        } else {
            origin = .fromCenter
        }

        panel.startLiquidDismiss(origin: origin) { [weak self, weak panel] in
            guard let self, self.hideGeneration == expectedGen else { return }
            self.isDismissing = false
            panel?.orderOut(nil)
            panel?.alphaValue = 1
            panel?.resetLiquidSurfaceForReuse()
            self.coordinator.isContentRevealed = false
            self.onDidHide?()
        }
    }

    func triggerOCRCapture(
        preferredCompanionFrame: NSRect? = nil,
        onVisibilityChange: @escaping @MainActor () -> Void = {}
    ) {
        let wasVisible = isVisible
        if wasVisible {
            panel?.orderOut(nil)
            onVisibilityChange()
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let presentAtAnchor: (Bool) -> Void = { shouldFocus in
                if let preferredCompanionFrame {
                    self.showAbove(companionFrame: preferredCompanionFrame, focusComposer: shouldFocus)
                } else {
                    self.show(focusComposer: shouldFocus)
                }
            }

            do {
                guard let capture = try await ScreenOCRService.shared.captureRegion() else {
                    if wasVisible {
                        presentAtAnchor(false)
                        onVisibilityChange()
                    }
                    return
                }

                self.coordinator.beginOCRCaptureState()
                presentAtAnchor(false)
                onVisibilityChange()

                let text = try await ScreenOCRService.recognizeText(in: capture.image)
                self.coordinator.finishOCRCapture(text: text, imageData: capture.pngData)
                self.focusComposer()
            } catch {
                self.coordinator.cancelOCRCapture()
                self.coordinator.errorMessage = "截图识别失败：\(error.localizedDescription)"
                presentAtAnchor(false)
                onVisibilityChange()
            }
        }
    }

    func updatePreferredContentHeight(_ measured: CGFloat) {
        let clamped = min(max(ceil(measured), GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        guard abs(clamped - lastDesiredHeight) > 1.0 || abs(preferredWidth - (panel?.frame.width ?? 0)) > 1.0 else {
            return
        }
        lastDesiredHeight = clamped
        guard let panel, panel.isVisible else { return }
        resizePanelToFit(height: clamped, animated: true)
    }

    func updateAppearance(_ mode: AppearanceMode) {
        panel?.updateAppearance(mode)
    }

    func focusComposer() {
        guard let panel, panel.isVisible, !isDismissing else { return }
        panel.makeKeyAndOrderFront(nil)
        let targetID = coordinator.windowID
        NotificationCenter.default.post(name: .vesperFocusComposer, object: targetID)
        // Also retry once on the next runloop turn in case a newly created panel hasn't mounted IMEComposerTextView yet.
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible, !self.isDismissing else { return }
            panel.makeKeyAndOrderFront(nil)
            NotificationCenter.default.post(name: .vesperFocusComposer, object: targetID)
        }
    }

    // MARK: - Private

    private func presentPanel(
        _ panel: GlassCardPanel,
        origin: CGPoint,
        size: CGSize,
        focusComposer shouldFocus: Bool
    ) {
        let wasHiddenOrDismissing = !panel.isVisible || isDismissing
        hideGeneration &+= 1
        isDismissing = false
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if wasHiddenOrDismissing {
            panel.cancelLiquidAnimation()
            let targetFrame = NSRect(origin: origin, size: size)
            panel.setFrame(targetFrame, display: false)
            coordinator.isWindowFocused = shouldFocus
            panel.setFocusedAppearance(shouldFocus, animated: false)

            let unfoldOrigin: LiquidUnfoldOrigin
            if isBranch {
                unfoldOrigin = .fromLeftEdge
            } else if isCompanionDocked {
                unfoldOrigin = .aboveCompanion
            } else {
                unfoldOrigin = .fromCenter
            }

            coordinator.isContentRevealed = reduceMotion
            // Stage the seed droplet geometry BEFORE ordering on screen so AppKit never flashes a
            // full-size frame, order on screen at alpha 0 to clear any deferred closed-window
            // layout in NSGlassEffectView, then kick off the two-stage liquid flow (up -> right).
            panel.alphaValue = 0
            if !reduceMotion {
                panel.prepareForLiquidUnfold(origin: unfoldOrigin)
            }
            panel.makeKeyAndOrderFront(nil)
            panel.startLiquidUnfold(origin: unfoldOrigin)

            if !reduceMotion {
                let revealGen = hideGeneration
                // Begin washing content left-to-right right as Stage 1 (upward rise) crests into
                // Stage 2 (rightward flow) so the rising glass filament stays pure liquid refraction.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    guard let self, self.hideGeneration == revealGen else { return }
                    self.coordinator.isContentRevealed = true
                }
            }
        } else {
            panel.cancelLiquidAnimation()
            panel.makeKeyAndOrderFront(nil)
            panel.setFocusedAppearance(true, animated: true)
            coordinator.isContentRevealed = true
            resizePanelToFit(height: size.height, animated: true)
        }

        if shouldFocus {
            focusComposer()
        }
    }

    private var preferredWidth: CGFloat {
        if let squeezedWidthOverride {
            return squeezedWidthOverride
        }
        return idealWidth
    }

    private func ensurePanel() -> GlassCardPanel {
        if let panel { return panel }

        let rootView = UnifiedCardView(
            coordinator: coordinator,
            onPreferredHeightChange: { [weak self] height in
                self?.updatePreferredContentHeight(height)
            },
            onLayoutModeChange: { [weak self] in
                guard let self else { return }
                self.resizePanelToFit(height: self.lastDesiredHeight, animated: true)
                self.onWidthModeChanged?()
            },
            onOpenSettings: { [weak self] in
                self?.onOpenSettings?()
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let rect = NSRect(x: 0, y: 0, width: preferredWidth, height: GlassTokens.minPanelHeight)
        let newPanel = GlassCardPanel(contentRect: rect, rootView: rootView)
        newPanel.level = coordinator.isPinned ? .statusBar : .floating
        newPanel.onBodySelectionMouseUp = { [weak self] in
            self?.scheduleOwnSelectionProbe()
        }
        newPanel.onEscapePressed = { [weak self] in
            guard let self else { return false }
            self.coordinator.handleEscape()
            return true
        }
        newPanel.onCommandShortcut = { [weak self] shortcut in
            guard let self else { return false }
            switch shortcut {
            case .newChat:
                self.coordinator.startNewConversation()
                return true
            case .togglePin:
                self.coordinator.togglePin()
                return true
            case .copyContext:
                self.coordinator.copyContextOrLatestAnswer()
                return true
            case .attachFullScreen:
                self.onRequestCaptureFullScreen?()
                return true
            case .openSettings:
                self.onOpenSettings?()
                return true
            case .undoRestore:
                if self.coordinator.composerText.isEmpty && self.coordinator.hasPreviousSessionToRestore {
                    self.coordinator.restoreLatestSession()
                    return true
                }
                return false
            }
        }

        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: newPanel,
            queue: .main
        ) { [weak self, weak newPanel] _ in
            MainActor.assumeIsolated {
                self?.coordinator.isWindowFocused = true
                newPanel?.setFocusedAppearance(true, animated: true)
                self?.onDidBecomeKey?()
            }
        }

        resignKeyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: newPanel,
            queue: .main
        ) { [weak self, weak newPanel] _ in
            MainActor.assumeIsolated {
                self?.coordinator.isWindowFocused = false
                newPanel?.setFocusedAppearance(false, animated: true)
            }
        }

        panel = newPanel
        return newPanel
    }

    private func scheduleOwnSelectionProbe() {
        selectionProbeTask?.cancel()
        selectionProbeTask = Task { @MainActor [weak self] in
            // Let Textual/SwiftUI settle selection range after mouseUp, then read strictly on @MainActor.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let self, let panel = self.panel, panel.isVisible else { return }
            if let selected = self.ownSelectionReader.selectedText(in: panel) {
                self.coordinator.receiveOwnWindowSelection(selected)
            }
        }
    }

    private func resizePanelToFit(height: CGFloat, animated: Bool) {
        guard let panel else { return }
        let targetWidth = preferredWidth
        let targetHeight = min(max(height, GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        let current = panel.frame

        let screen = screenContaining(point: CGPoint(x: current.midX, y: current.midY))
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newFrame = CompanionAnchorLayout.resizedFrame(
            currentFrame: current,
            targetSize: CGSize(width: targetWidth, height: targetHeight),
            growsUpward: growsUpwardAnchor,
            visibleFrame: visible,
            margin: GlassTokens.screenMargin
        )
        guard abs(newFrame.origin.x - current.origin.x) > 0.5
            || abs(newFrame.origin.y - current.origin.y) > 0.5
            || abs(newFrame.width - current.width) > 0.5
            || abs(newFrame.height - current.height) > 0.5 else {
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            panel.setFrame(newFrame, display: true)
            return
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = coordinator.isStreaming ? GlassTokens.streamingResizeDuration : GlassTokens.resizeDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(newFrame, display: true)
        }
    }

    private func placedOrigin(anchor: CGPoint, size: CGSize) -> CGPoint {
        let screen = screenContaining(point: anchor) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin = GlassTokens.screenMargin

        var x = anchor.x - size.width * 0.35
        var y = anchor.y - size.height - 14

        if y < visible.minY + margin {
            y = anchor.y + 18
        }
        x = min(max(x, visible.minX + margin), visible.maxX - size.width - margin)
        y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)
        return CGPoint(x: x, y: y)
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func syncAccessibilitySurface() {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        panel?.setReduceTransparency(reduced)
    }
}

extension Notification.Name {
    static let vesperFocusComposer = Notification.Name("com.guan.Vesper.focusComposer")
}
