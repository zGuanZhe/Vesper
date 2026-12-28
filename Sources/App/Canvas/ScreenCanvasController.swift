import AppKit
import OSLog
import QuartzCore
import SwiftUI
import VesperCore

/// Orchestrates the system-wide ephemeral screen scratchpad ("屏上画板"):
/// - Full-screen transparent overlay panel on the active display (works over native fullscreen apps)
/// - Floating Liquid Glass pill toolbar that auto-dims during active strokes and stays clickable in pass-through
/// - Seamless "Ask Hiyori" capture combining the user's ink with underlying screen content
@MainActor
final class ScreenCanvasController {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "screenCanvas")
    private static let forwardedScrollMagic: Int64 = 0x5653_5052

    private let settingsStore: SettingsStore
    private let pinnedSnips: PinnedSnipManager
    private let document = ScreenCanvasDocument()
    private let viewModel = ScreenCanvasViewModel()

    private var overlayPanel: ScreenCanvasOverlayPanel?
    private var canvasView: ScreenCanvasView?
    private var toolbarPanel: ScreenCanvasToolbarPanel?
    private var activeScreen: NSScreen?
    private var previousFrontApp: NSRunningApplication?
    private var isToolbarHiddenByUser: Bool = false
    private var autoCloseCanvasAfterSnip: Bool = false
    private var isAutoScrollPassThrough: Bool = false
    private var isTouchScrollActive: Bool = false
    private var resumeAfterScrollWorkItem: DispatchWorkItem?
    private var toastDismissWorkItem: DispatchWorkItem?
    private nonisolated(unsafe) var globalScrollMonitor: Any?

    var onVisibilityChanged: ((Bool) -> Void)?
    var onAskHiyoriWithImage: ((ImageAttachment) -> Void)?

    init(settingsStore: SettingsStore = .shared, pinnedSnips: PinnedSnipManager) {
        self.settingsStore = settingsStore
        self.pinnedSnips = pinnedSnips
        wireViewModel()
    }

    deinit {
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
        }
    }

    var isOpen: Bool {
        overlayPanel?.isVisible == true
    }

    func toggle() {
        if isOpen {
            if document.isPassThrough {
                // Pressing ⌥W while in pass-through resumes drawing immediately (super ergonomic!)
                setPassThrough(false)
            } else {
                close()
            }
        } else {
            open()
        }
    }

    /// Launches directly into marquee Snip-to-Pin mode (triggered via `⌥P` or card `[贴图]`).
    /// When opened from outside an active drawing session, the overlay closes automatically once
    /// the cutout pin is created so only the floating pin remains on desktop.
    func openDirectlyForSnip() {
        let wasAlreadyOpen = isOpen
        if !wasAlreadyOpen {
            open()
        }
        autoCloseCanvasAfterSnip = !wasAlreadyOpen
        setSnipMode(true)
    }

    func syncPenWidthFromSettings() {
        document.penWidth = min(max(settingsStore.settings.canvasDefaultPenWidth, 1.8), 16.0)
        syncViewModel()
        canvasView?.needsDisplay = true
    }

    func open() {
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let targetScreen else { return }

        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontApp = front
        }

        if settingsStore.settings.canvasAutoClearOnExit && !isOpen {
            document.resetForFreshSession()
            viewModel.showHintBanner = true
        }
        document.activeTool = .pen
        document.penWidth = min(max(settingsStore.settings.canvasDefaultPenWidth, 1.8), 16.0)
        document.backdropMode = .clear
        document.laserFadeEnabled = false
        document.followScrollEnabled = settingsStore.settings.canvasFollowScrollByDefault
        document.isPassThrough = false
        autoCloseCanvasAfterSnip = false
        viewModel.isSnippingPin = false
        canvasView?.isSnipSelectionMode = false
        isAutoScrollPassThrough = false
        isTouchScrollActive = false
        resumeAfterScrollWorkItem?.cancel()
        resumeAfterScrollWorkItem = nil
        isToolbarHiddenByUser = false
        activeScreen = targetScreen

        ensureWindows(for: targetScreen)
        applyAppearance(settingsStore.settings.appearance)
        installGlobalScrollMonitorIfNeeded()

        guard let overlayPanel, let canvasView, let toolbarPanel else { return }
        overlayPanel.setFrame(targetScreen.frame, display: true)
        canvasView.frame = NSRect(origin: .zero, size: targetScreen.frame.size)
        overlayPanel.ignoresMouseEvents = false

        positionToolbar(toolbarPanel, on: targetScreen)
        syncViewModel()

        // Activate in place (LSUIElement + .canJoinAllSpaces + .fullScreenAuxiliary stays inside
        // the user's current Space / fullscreen app) so AppKit reliably routes indirect NSTouch
        // events and single-key shortcuts to ScreenCanvasView.
        NSApp.activate(ignoringOtherApps: true)
        overlayPanel.makeKeyAndOrderFront(nil)
        overlayPanel.makeFirstResponder(canvasView)
        overlayPanel.invalidateCursorRects(for: canvasView)
        canvasView.refreshCursorFromCurrentLocation()
        toolbarPanel.alphaValue = 1.0
        toolbarPanel.ignoresMouseEvents = false
        toolbarPanel.orderFrontRegardless()

        onVisibilityChanged?(true)
        Self.logger.info("canvas opened on screen \(Int(targetScreen.frame.width))x\(Int(targetScreen.frame.height))")
    }

    func close() {
        guard isOpen else { return }
        removeGlobalScrollMonitor()
        resumeAfterScrollWorkItem?.cancel()
        resumeAfterScrollWorkItem = nil
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        viewModel.isSnippingPin = false
        viewModel.toastMessage = nil
        viewModel.toastFileURL = nil
        canvasView?.isSnipSelectionMode = false
        isAutoScrollPassThrough = false
        isTouchScrollActive = false
        canvasView?.resetTransientInput()
        canvasView?.stopDisplayLink()
        overlayPanel?.orderOut(nil)
        toolbarPanel?.orderOut(nil)

        if settingsStore.settings.canvasAutoClearOnExit {
            document.resetForFreshSession()
        } else {
            document.isPassThrough = false
        }

        restorePreviousFrontAppIfNeeded()
        onVisibilityChanged?(false)
        Self.logger.info("canvas closed")
    }

    func setPassThrough(_ passThrough: Bool) {
        guard isOpen, let overlayPanel, let canvasView else { return }
        resumeAfterScrollWorkItem?.cancel()
        resumeAfterScrollWorkItem = nil
        isAutoScrollPassThrough = false
        isTouchScrollActive = false
        if passThrough {
            viewModel.isSnippingPin = false
            canvasView.isSnipSelectionMode = false
        }
        document.isPassThrough = passThrough
        canvasView.resetTransientInput()
        overlayPanel.ignoresMouseEvents = passThrough
        toolbarPanel?.setDimmedForActiveStroke(false)

        if passThrough {
            restorePreviousFrontAppIfNeeded()
        } else {
            if let front = NSWorkspace.shared.frontmostApplication,
               front.bundleIdentifier != Bundle.main.bundleIdentifier {
                previousFrontApp = front
            }
            NSApp.activate(ignoringOtherApps: true)
            overlayPanel.makeKeyAndOrderFront(nil)
            overlayPanel.makeFirstResponder(canvasView)
        }
        overlayPanel.invalidateCursorRects(for: canvasView)
        if !passThrough {
            canvasView.refreshCursorFromCurrentLocation()
        }
        syncViewModel()
        canvasView.refreshCanvas()
    }

    func updateAppearance(_ mode: AppearanceMode) {
        applyAppearance(mode)
        canvasView?.needsDisplay = true
    }

    func syncPinHistoryState() {
        viewModel.canRestoreLastPin = pinnedSnips.canRestoreLastClosed
    }

    func restoreLastClosedPin() {
        if pinnedSnips.restoreLastClosedPin() {
            syncPinHistoryState()
            if isOpen {
                showToast("已恢复上次关闭的桌面贴图", fileURL: nil)
            }
        }
    }

    // MARK: - Snip-to-Floating-Pin & Annotated Screen Snapshot Save

    func setSnipMode(_ enabled: Bool) {
        guard isOpen, let canvasView else { return }
        if enabled && document.isPassThrough {
            setPassThrough(false)
        }
        if !enabled && autoCloseCanvasAfterSnip {
            autoCloseCanvasAfterSnip = false
            close()
            return
        }
        viewModel.isSnippingPin = enabled
        canvasView.isSnipSelectionMode = enabled
        if enabled {
            clearToast()
        }
        recenterToolbarIfNeeded()
    }

    private func handleSnipRectCompleted(_ viewRect: CGRect) {
        guard isOpen,
              let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first,
              let canvasView else { return }

        viewModel.isSnippingPin = false
        canvasView.isSnipSelectionMode = false

        let screenRect = NSRect(
            x: screen.frame.origin.x + viewRect.origin.x,
            y: screen.frame.origin.y + viewRect.origin.y,
            width: viewRect.width,
            height: viewRect.height
        ).integral

        let wasToolbarVisible = toolbarPanel?.isVisible == true
        toolbarPanel?.orderOut(nil)
        canvasView.setSuppressChromeForCapture(true)

        let shouldAutoClose = autoCloseCanvasAfterSnip
        autoCloseCanvasAfterSnip = false

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(45))

            let captured = try? await ScreenOCRService.shared.captureLosslessPNG(rect: screenRect)
            canvasView.setSuppressChromeForCapture(false)

            if let captured {
                if shouldAutoClose {
                    self.close()
                } else if wasToolbarVisible && self.isOpen && !self.isToolbarHiddenByUser {
                    self.toolbarPanel?.orderFrontRegardless()
                }
                self.pinnedSnips.addPin(
                    image: captured.image,
                    pngData: captured.pngData,
                    screenRect: screenRect
                )
                if !shouldAutoClose && self.isOpen {
                    self.showToast("已切出悬浮贴图（可拖动 / 滚轮缩放 / 双击关闭）", fileURL: nil)
                }
            } else if shouldAutoClose {
                self.close()
            } else if wasToolbarVisible && self.isOpen && !self.isToolbarHiddenByUser {
                self.toolbarPanel?.orderFrontRegardless()
            }
        }
    }

    func saveAnnotatedScreenSnapshot() {
        guard isOpen, !viewModel.isSavingSnapshot,
              let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first,
              let canvasView else { return }

        viewModel.isSavingSnapshot = true
        viewModel.isSnippingPin = false
        canvasView.isSnipSelectionMode = false
        clearToast()

        let wasToolbarVisible = toolbarPanel?.isVisible == true
        toolbarPanel?.orderOut(nil)
        canvasView.setSuppressChromeForCapture(true)

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(45))

            let savedURL = try? await ScreenOCRService.shared.saveAnnotatedSnapshot(
                rect: screen.frame,
                customDirectory: self.settingsStore.settings.canvasSnapshotDirectory
            )
            canvasView.setSuppressChromeForCapture(false)
            self.viewModel.isSavingSnapshot = false
            if wasToolbarVisible && self.isOpen && !self.isToolbarHiddenByUser {
                self.toolbarPanel?.orderFrontRegardless()
            }

            if let savedURL {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                self.showToast("已保存涂鸦截图到桌面（已复制）", fileURL: savedURL)
            } else {
                self.showToast("保存截图失败，请检查录屏权限", fileURL: nil)
            }
        }
    }

    private func showToast(_ message: String, fileURL: URL?) {
        toastDismissWorkItem?.cancel()
        viewModel.toastMessage = message
        viewModel.toastFileURL = fileURL
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.clearToast()
            }
        }
        toastDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: item)
    }

    private func clearToast() {
        toastDismissWorkItem?.cancel()
        toastDismissWorkItem = nil
        viewModel.toastMessage = nil
        viewModel.toastFileURL = nil
    }

    private func recenterToolbarIfNeeded() {
        guard let toolbarPanel, let screen = activeScreen else { return }
        toolbarPanel.contentView?.layoutSubtreeIfNeeded()
        let fitting = toolbarPanel.contentView?.fittingSize ?? toolbarPanel.frame.size
        let current = toolbarPanel.frame
        let newX = min(max(current.midX - fitting.width * 0.5, screen.visibleFrame.minX + 12), screen.visibleFrame.maxX - fitting.width - 12)
        toolbarPanel.setFrame(NSRect(x: newX, y: current.origin.y, width: fitting.width, height: fitting.height), display: true)
    }

    // MARK: - Vesper Synergy: Capture Annotated Region -> Ask Hiyori

    func askHiyoriWithCurrentCanvas() {
        guard isOpen, !viewModel.isCapturingForHiyori else { return }
        guard let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first,
              let canvasView else {
            return
        }

        viewModel.isCapturingForHiyori = true
        let now = CACurrentMediaTime()
        let onScreenStrokes = document.onScreenStrokesInViewCoordinates(at: now, viewBounds: canvasView.bounds)
        let captureRectInView = CanvasStrokeGeometry.captureRegion(
            for: onScreenStrokes,
            within: canvasView.bounds
        ) ?? canvasView.bounds

        // Hide ONLY the toolbar and perimeter/cursor chrome so screencapture composites the
        // user's clean ink directly over the underlying Obsidian / browser / video pixels.
        let wasToolbarVisible = toolbarPanel?.isVisible == true
        toolbarPanel?.orderOut(nil)
        canvasView.setSuppressChromeForCapture(true)

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(50))

            let screenRect = NSRect(
                x: screen.frame.origin.x + captureRectInView.origin.x,
                y: screen.frame.origin.y + captureRectInView.origin.y,
                width: captureRectInView.width,
                height: captureRectInView.height
            )

            let attachment = try? await ScreenOCRService.shared.captureScreenRect(
                screenRect,
                label: onScreenStrokes.isEmpty ? "当前屏幕" : "屏上圈画"
            )

            canvasView.setSuppressChromeForCapture(false)
            self.viewModel.isCapturingForHiyori = false

            if let attachment {
                self.close()
                self.onAskHiyoriWithImage?(attachment)
            } else if wasToolbarVisible && self.isOpen {
                self.toolbarPanel?.orderFrontRegardless()
            }
        }
    }

    // MARK: - Private Setup & Wiring

    private func ensureWindows(for screen: NSScreen) {
        if overlayPanel == nil {
            let view = ScreenCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size), document: document)
            view.onDocumentChanged = { [weak self] in
                guard let self else { return }
                let widthChanged = abs(self.settingsStore.settings.canvasDefaultPenWidth - self.document.penWidth) > 0.05
                if widthChanged {
                    self.settingsStore.settings.canvasDefaultPenWidth = self.document.penWidth
                    self.showToast(String(format: "画笔粗细 %.1f pt", self.document.penWidth), fileURL: nil)
                }
                self.syncViewModel()
            }
            view.onInkingActivityChanged = { [weak self] inking in
                guard let self, !self.document.isPassThrough else { return }
                self.toolbarPanel?.setDimmedForActiveStroke(inking)
            }
            view.onVisualStateChanged = { [weak self] visual in
                self?.viewModel.inkVisualState = visual
            }
            view.onRequestTogglePassThrough = { [weak self] in
                guard let self else { return }
                self.setPassThrough(!self.document.isPassThrough)
            }
            view.onRequestToggleToolbar = { [weak self] in
                self?.toggleToolbarVisibility()
            }
            view.onRequestToggleSnipMode = { [weak self] in
                guard let self else { return }
                self.setSnipMode(!self.viewModel.isSnippingPin)
            }
            view.onRequestRestoreLastPin = { [weak self] in
                self?.restoreLastClosedPin()
            }
            view.onRequestSaveSnapshot = { [weak self] in
                self?.saveAnnotatedScreenSnapshot()
            }
            view.onSnipRectCompleted = { [weak self] rect in
                self?.handleSnipRectCompleted(rect)
            }
            view.onSnipModeCancelled = { [weak self] in
                self?.setSnipMode(false)
            }
            view.onRequestAskHiyori = { [weak self] in
                self?.askHiyoriWithCurrentCanvas()
            }
            view.onRequestClose = { [weak self] in
                self?.close()
            }
            view.onTwoFingerTouchDetected = { [weak self] in
                self?.beginAutoScrollPassThrough()
            }
            view.onDirectScrollWheel = { [weak self] event in
                self?.handleDirectScrollWheel(event)
            }

            let panel = ScreenCanvasOverlayPanel(screenFrame: screen.frame, canvasView: view)
            self.canvasView = view
            self.overlayPanel = panel
        }

        if toolbarPanel == nil {
            let root = ScreenCanvasToolbarView(viewModel: viewModel)
            self.toolbarPanel = ScreenCanvasToolbarPanel(rootView: root)
        }
    }

    private func wireViewModel() {
        viewModel.onSelectTool = { [weak self] tool in
            guard let self else { return }
            let targetTool: CanvasTool = (tool == .eraser) ? .eraser : .pen
            if !self.document.isPassThrough && !self.viewModel.isSnippingPin && self.document.activeTool == targetTool {
                // Clicking the active pen/eraser deselects it -> free pointer / window-switching mode.
                self.setPassThrough(true)
                return
            }
            self.document.activeTool = targetTool
            if self.viewModel.isSnippingPin {
                self.setSnipMode(false)
            }
            if self.document.isPassThrough {
                self.setPassThrough(false)
            } else {
                self.syncViewModel()
                self.canvasView?.needsDisplay = true
            }
        }
        viewModel.onSelectColor = { [weak self] color in
            guard let self else { return }
            self.document.activeTool = .pen
            self.document.activeColor = color
            if self.viewModel.isSnippingPin {
                self.setSnipMode(false)
            }
            if self.document.isPassThrough {
                self.setPassThrough(false)
            } else {
                self.syncViewModel()
                self.canvasView?.needsDisplay = true
            }
        }
        viewModel.onTogglePassThrough = { [weak self] in
            guard let self else { return }
            self.setPassThrough(!self.document.isPassThrough)
        }
        viewModel.onToggleSnipMode = { [weak self] in
            guard let self else { return }
            self.setSnipMode(!self.viewModel.isSnippingPin)
        }
        viewModel.onRestoreLastPin = { [weak self] in
            self?.restoreLastClosedPin()
        }
        viewModel.onUndo = { [weak self] in
            guard let self else { return }
            self.document.undo()
            self.syncViewModel()
            self.canvasView?.refreshCanvas()
        }
        viewModel.onClear = { [weak self] in
            guard let self else { return }
            self.document.clearAll()
            self.syncViewModel()
            self.canvasView?.refreshCanvas()
        }
        viewModel.onSaveSnapshot = { [weak self] in
            self?.saveAnnotatedScreenSnapshot()
        }
        viewModel.onRevealToastFile = { [weak self] in
            guard let url = self?.viewModel.toastFileURL else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        viewModel.onAskHiyori = { [weak self] in
            self?.askHiyoriWithCurrentCanvas()
        }
        viewModel.onClose = { [weak self] in
            self?.close()
        }
    }

    private func toggleToolbarVisibility() {
        guard let toolbarPanel else { return }
        isToolbarHiddenByUser.toggle()
        if isToolbarHiddenByUser {
            toolbarPanel.orderOut(nil)
        } else {
            toolbarPanel.orderFrontRegardless()
        }
    }

    private func positionToolbar(_ panel: ScreenCanvasToolbarPanel, on screen: NSScreen) {
        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? CGSize(width: 390, height: 76)
        let size = CGSize(width: max(fitting.width, 320), height: max(fitting.height, 52))
        let visible = screen.visibleFrame
        let x = visible.midX - size.width * 0.5
        let y = visible.minY + 18
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        let app: NSAppearance?
        switch mode {
        case .system: app = nil
        case .light: app = NSAppearance(named: .aqua)
        case .dark: app = NSAppearance(named: .darkAqua)
        }
        overlayPanel?.appearance = app
        toolbarPanel?.updateAppearance(mode)
    }

    private func syncViewModel() {
        viewModel.sync(
            from: document,
            canRestoreLastPin: pinnedSnips.canRestoreLastClosed,
            now: CACurrentMediaTime()
        )
    }

    // MARK: - Seamless Scroll-Through & Follow-Scroll Synchronization

    private func installGlobalScrollMonitorIfNeeded() {
        guard globalScrollMonitor == nil else { return }
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalScrollWheel(event)
            }
        }
    }

    private func removeGlobalScrollMonitor() {
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
            self.globalScrollMonitor = nil
        }
    }

    private func beginAutoScrollPassThrough() {
        guard isOpen, !document.isPassThrough, let overlayPanel else { return }
        if !isAutoScrollPassThrough {
            isAutoScrollPassThrough = true
            overlayPanel.ignoresMouseEvents = true
            toolbarPanel?.setDimmedForActiveStroke(false)
        }
        // Watchdog in case 2 fingers touched down briefly without generating any scrollWheel event.
        scheduleResumeAfterScroll(delay: 0.26)
    }

    private func handleDirectScrollWheel(_ event: NSEvent) {
        guard isOpen, !document.isPassThrough else { return }
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Self.forwardedScrollMagic {
            return
        }
        beginAutoScrollPassThrough()
        // Re-post this first scroll event so WindowServer routes it cleanly to the underlying app
        // now that `ignoresMouseEvents == true` (our global monitor will then receive and track it).
        if let cgCopy = event.cgEvent?.copy() {
            cgCopy.setIntegerValueField(.eventSourceUserData, value: Self.forwardedScrollMagic)
            cgCopy.post(tap: .cghidEventTap)
        }
    }

    private func handleGlobalScrollWheel(_ event: NSEvent) {
        guard isOpen else { return }
        // Ignore scrolls occurring on a different monitor than the active canvas display.
        if let activeScreen, !activeScreen.frame.contains(NSEvent.mouseLocation) {
            return
        }

        let dx = event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaX)
            : Double(event.scrollingDeltaX) * 12.0
        let dy = event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaY)
            : Double(event.scrollingDeltaY) * 12.0

        if document.followScrollEnabled && abs(dy) > 0.01 {
            document.applyScrollDelta(scrollingDeltaX: dx, scrollingDeltaY: dy)
            canvasView?.needsDisplay = true
        }

        guard isAutoScrollPassThrough && !document.isPassThrough else { return }

        let phase = event.phase
        let momentum = event.momentumPhase

        if phase.contains(.began) || phase.contains(.changed) {
            isTouchScrollActive = true
            // Keep pass-through alive while 2 fingers stay on trackpad (safety cap 1.6s).
            scheduleResumeAfterScroll(delay: 1.6)
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            isTouchScrollActive = false
            if momentum.isEmpty {
                // Brief 60ms window to catch momentumPhase == .began if the user flicked.
                scheduleResumeAfterScroll(delay: 0.06)
            }
        }

        if momentum.contains(.began) || momentum.contains(.changed) {
            scheduleResumeAfterScroll(delay: 0.16)
        } else if momentum.contains(.ended) || momentum.contains(.cancelled) {
            scheduleResumeAfterScroll(delay: 0.025)
        } else if phase.isEmpty && momentum.isEmpty {
            // Discrete external mouse wheel tick.
            scheduleResumeAfterScroll(delay: 0.18)
        }
    }

    private func scheduleResumeAfterScroll(delay: TimeInterval) {
        resumeAfterScrollWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.endAutoScrollPassThrough()
            }
        }
        resumeAfterScrollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func endAutoScrollPassThrough() {
        resumeAfterScrollWorkItem = nil
        guard isOpen, isAutoScrollPassThrough, !document.isPassThrough else { return }
        isAutoScrollPassThrough = false
        isTouchScrollActive = false
        overlayPanel?.ignoresMouseEvents = false
        overlayPanel?.makeKeyAndOrderFront(nil)
        if let canvasView {
            overlayPanel?.makeFirstResponder(canvasView)
            overlayPanel?.invalidateCursorRects(for: canvasView)
            canvasView.refreshCursorFromCurrentLocation()
        }
    }

    private func restorePreviousFrontAppIfNeeded() {
        if let previousFrontApp, !previousFrontApp.isTerminated {
            previousFrontApp.activate()
        }
    }
}
