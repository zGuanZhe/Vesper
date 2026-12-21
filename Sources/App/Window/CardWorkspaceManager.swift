import AppKit
import Foundation
import GlintCore

/// Coordinates the primary Glint card window plus any number of simultaneous side-by-side branch windows.
@MainActor
final class CardWorkspaceManager {
    let settingsStore: SettingsStore
    let sessionStore: any SessionStoreProtocol
    let primaryController: CardPanelController

    private var branchControllers: [UUID: CardPanelController] = [:]
    private weak var lastActiveController: CardPanelController?
    private let selectionService = SelectionCaptureService()

    var onOpenSettings: (() -> Void)? {
        didSet {
            primaryController.onOpenSettings = onOpenSettings
            for branch in branchControllers.values {
                branch.onOpenSettings = onOpenSettings
            }
        }
    }

    init(
        settingsStore: SettingsStore = .shared,
        sessionStore: any SessionStoreProtocol = InMemorySessionStore(capacity: 12)
    ) {
        self.settingsStore = settingsStore
        self.sessionStore = sessionStore
        let primaryCoordinator = CardSessionCoordinator(
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )
        self.primaryController = CardPanelController(coordinator: primaryCoordinator, isBranch: false)
        self.lastActiveController = primaryController

        wireController(primaryController)

        selectionService.isEnabled = { [weak self] in
            guard let self else { return false }
            return self.hasAnyVisibleCard && self.settingsStore.settings.autoCaptureSelectionWhileOpen
        }
        selectionService.isOwnWindowKey = { [weak self] in
            guard let self else { return false }
            return self.allControllers.contains { $0.isKeyWindow }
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
        primaryController.toggleFromHotkey()
        syncSelectionMonitor()
    }

    func triggerOCRCapture() {
        let target = primaryController
        target.triggerOCRCapture { [weak self] in
            self?.syncSelectionMonitor()
        }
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
        }
        syncSelectionMonitor()
    }
    #endif

    // MARK: - Recursive Multi-Window Branching

    private func spawnBranch(from parent: CardPanelController, request: BranchLaunchRequest) {
        let branchCoordinator = CardSessionCoordinator(
            settingsStore: settingsStore,
            sessionStore: sessionStore
        )
        let branchController = CardPanelController(coordinator: branchCoordinator, isBranch: true)
        branchController.onOpenSettings = onOpenSettings
        wireController(branchController)

        let id = branchCoordinator.windowID
        branchControllers[id] = branchController

        branchCoordinator.bootstrapAsBranch(from: request)

        let parentFrame = parent.currentFrame ?? NSRect(x: 200, y: 200, width: GlassTokens.expandedWidth, height: 320)
        let initialSize = CGSize(width: GlassTokens.expandedWidth, height: 220)
        let origin = computeBranchOrigin(beside: parentFrame, size: initialSize)
        branchController.showAtOrigin(origin, initialSize: initialSize, focusComposer: true)
        lastActiveController = branchController
        syncSelectionMonitor()
    }

    private func computeBranchOrigin(beside parentFrame: NSRect, size: CGSize) -> CGPoint {
        let center = CGPoint(x: parentFrame.midX, y: parentFrame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin = GlassTokens.screenMargin
        let gap: CGFloat = 14

        let existingFrames = allControllers.compactMap { $0.isVisible ? $0.currentFrame : nil }

        // Candidate 1: cleanly to the right of parent, top-aligned.
        let rightCandidate = CGPoint(x: parentFrame.maxX + gap, y: parentFrame.maxY - size.height)
        if fits(origin: rightCandidate, size: size, in: visible, margin: margin),
           !heavilyOverlaps(origin: rightCandidate, size: size, existing: existingFrames) {
            return rightCandidate
        }

        // Candidate 2: cleanly to the left of parent, top-aligned.
        let leftCandidate = CGPoint(x: parentFrame.minX - size.width - gap, y: parentFrame.maxY - size.height)
        if fits(origin: leftCandidate, size: size, in: visible, margin: margin),
           !heavilyOverlaps(origin: leftCandidate, size: size, existing: existingFrames) {
            return leftCandidate
        }

        // Candidate 3: right side even if slightly overlapping an older sibling, before falling back to cascade.
        if fits(origin: rightCandidate, size: size, in: visible, margin: margin) {
            return CGPoint(
                x: min(rightCandidate.x, visible.maxX - size.width - margin),
                y: max(visible.minY + margin, rightCandidate.y - 26)
            )
        }

        // Candidate 4: diagonal cascade from parent top-left, clamped to visible screen.
        let cascadeX = min(max(parentFrame.origin.x + 32, visible.minX + margin), visible.maxX - size.width - margin)
        let cascadeY = min(max(parentFrame.maxY - size.height - 32, visible.minY + margin), visible.maxY - size.height - margin)
        return CGPoint(x: cascadeX, y: cascadeY)
    }

    private func fits(origin: CGPoint, size: CGSize, in visible: NSRect, margin: CGFloat) -> Bool {
        origin.x >= visible.minX + margin
            && origin.x + size.width <= visible.maxX - margin
            && origin.y >= visible.minY + margin
            && origin.y + size.height <= visible.maxY - margin
    }

    private func heavilyOverlaps(origin: CGPoint, size: CGSize, existing: [NSRect]) -> Bool {
        let rect = NSRect(origin: origin, size: size)
        return existing.contains { frame in
            let inter = frame.intersection(rect)
            guard !inter.isNull else { return false }
            return (inter.width * inter.height) > (rect.width * rect.height * 0.25)
        }
    }

    // MARK: - Wiring & Selection Monitor

    private func wireController(_ controller: CardPanelController) {
        controller.onDidBecomeKey = { [weak self, weak controller] in
            self?.lastActiveController = controller
        }
        controller.onDidHide = { [weak self, weak controller] in
            guard let self, let controller else { return }
            if controller.isBranch {
                self.branchControllers.removeValue(forKey: controller.coordinator.windowID)
                if self.lastActiveController === controller {
                    self.lastActiveController = self.primaryController
                }
            }
            self.syncSelectionMonitor()
        }
        controller.coordinator.onRequestBranch = { [weak self, weak controller] request in
            guard let self, let controller else { return }
            self.spawnBranch(from: controller, request: request)
        }
    }

    private func syncSelectionMonitor() {
        if hasAnyVisibleCard {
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
