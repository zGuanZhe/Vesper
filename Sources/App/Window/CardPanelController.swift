import AppKit
import SwiftUI
import GlintCore

@MainActor
final class CardPanelController {
    let coordinator: CardSessionCoordinator
    private let selectionService = SelectionCaptureService()
    private let ownSelectionReader = OwnWindowSelectionReader()
    private var panel: GlassCardPanel?
    private var lastDesiredHeight: CGFloat = GlassTokens.minPanelHeight
    private var focusComposerRequestToken: Int = 0
    private var selectionProbeTask: Task<Void, Never>?
    private var reduceTransparencyObserver: NSObjectProtocol?

    var onOpenSettings: (() -> Void)?

    init(coordinator: CardSessionCoordinator) {
        self.coordinator = coordinator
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
        GlassTuningConfig.shared.onChange = { [weak self] in
            self?.panel?.applyTuning()
        }

        selectionService.isEnabled = { [weak self] in
            guard let self else { return false }
            return self.isVisible && self.coordinator.settingsStore.settings.autoCaptureSelectionWhileOpen
        }
        selectionService.isOwnWindowKey = { [weak self] in
            guard let self else { return false }
            return self.panel?.isKeyWindow ?? false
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

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggleFromHotkey() {
        if let panel, panel.isVisible {
            if panel.isKeyWindow {
                hide()
            } else {
                panel.makeKeyAndOrderFront(nil)
                focusComposer()
            }
        } else {
            show(near: NSEvent.mouseLocation, focusComposer: true)
        }
    }

    func show(near anchorPoint: CGPoint? = nil, focusComposer shouldFocus: Bool = true) {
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

        if !panel.isVisible {
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let startFrame = NSRect(
                x: origin.x,
                y: reduceMotion ? origin.y : origin.y + 8,
                width: targetWidth,
                height: targetHeight
            )
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = reduceMotion ? 0.08 : 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(
                    NSRect(origin: origin, size: CGSize(width: targetWidth, height: targetHeight)),
                    display: true
                )
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
            resizePanelToFit(height: targetHeight, animated: true)
        }

        if shouldFocus {
            focusComposer()
        }

        selectionService.start { [weak self] captured in
            self?.coordinator.receiveExternalSelection(captured)
            self?.resizePanelToFit(height: self?.lastDesiredHeight ?? GlassTokens.minPanelHeight, animated: true)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        selectionService.stop()
        selectionProbeTask?.cancel()
        coordinator.markHidden()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let currentFrame = panel.frame
        let targetFrame = NSRect(
            x: currentFrame.origin.x,
            y: reduceMotion ? currentFrame.origin.y : currentFrame.origin.y + 6,
            width: currentFrame.width,
            height: currentFrame.height
        )

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduceMotion ? 0.06 : 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak panel] in
            MainActor.assumeIsolated {
                panel?.orderOut(nil)
                panel?.alphaValue = 1
            }
        })
    }

    func triggerOCRCapture() {
        let wasVisible = isVisible
        if wasVisible {
            // Temporarily hide so our own card isn't accidentally captured inside the screenshot.
            panel?.orderOut(nil)
            selectionService.stop()
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard let capture = try await ScreenOCRService.shared.captureRegion() else {
                    if wasVisible {
                        self.show(focusComposer: false)
                    }
                    return
                }

                self.coordinator.beginOCRCaptureState()
                self.show(near: capture.releasePoint, focusComposer: false)

                let text = try await ScreenOCRService.recognizeText(in: capture.image)
                self.coordinator.finishOCRCapture(text: text, imageData: capture.pngData)
                self.focusComposer()
            } catch {
                self.coordinator.cancelOCRCapture()
                self.coordinator.errorMessage = "截图识别失败：\(error.localizedDescription)"
                self.show(focusComposer: false)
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
        focusComposerRequestToken &+= 1
        panel?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .glintFocusComposer, object: nil)
    }

    // MARK: - Private

    private var preferredWidth: CGFloat {
        switch coordinator.phase {
        case .streaming, .conversing:
            return GlassTokens.expandedWidth
        default:
            return GlassTokens.compactWidth
        }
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
            },
            onOpenSettings: { [weak self] in
                self?.onOpenSettings?()
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let rect = NSRect(x: 0, y: 0, width: GlassTokens.compactWidth, height: GlassTokens.minPanelHeight)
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

        panel = newPanel
        return newPanel
    }

    private func scheduleOwnSelectionProbe() {
        selectionProbeTask?.cancel()
        selectionProbeTask = Task { @MainActor [weak self] in
            // Give SwiftUI/Textual selection state a tick to settle after mouseUp.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let self, let panel = self.panel, panel.isVisible else { return }
            if let selected = await self.ownSelectionReader.selectedText(in: panel) {
                self.coordinator.receiveOwnWindowSelection(selected)
            }
        }
    }

    private func resizePanelToFit(height: CGFloat, animated: Bool) {
        guard let panel else { return }
        let targetWidth = preferredWidth
        let targetHeight = min(max(height, GlassTokens.minPanelHeight), GlassTokens.maxPanelHeight)
        let current = panel.frame

        // Anchor the top-left corner so the header and close button never jump under the cursor.
        var newX = current.origin.x
        var newY = current.maxY - targetHeight

        let screen = screenContaining(point: CGPoint(x: current.midX, y: current.midY))
        if let visible = screen?.visibleFrame {
            let margin = GlassTokens.screenMargin
            newX = min(max(newX, visible.minX + margin), visible.maxX - targetWidth - margin)
            if newY < visible.minY + margin {
                newY = visible.minY + margin
            }
            if newY + targetHeight > visible.maxY - margin {
                newY = visible.maxY - targetHeight - margin
            }
        }

        let newFrame = NSRect(x: newX, y: newY, width: targetWidth, height: targetHeight)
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
    static let glintFocusComposer = Notification.Name("com.guan.Glint.focusComposer")
}
