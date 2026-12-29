import AppKit
import CoreGraphics
import Foundation
import OSLog

extension ScreenCanvasController {
    // MARK: - Seamless Scroll-Through & Follow-Scroll Synchronization

    func installGlobalScrollMonitorIfNeeded() {
        guard globalScrollMonitor == nil else { return }
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalScrollWheel(event)
            }
        }
    }

    func removeGlobalScrollMonitor() {
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
            self.globalScrollMonitor = nil
        }
    }

    func beginAutoScrollPassThrough() {
        guard isOpen, !document.isPassThrough, let overlayPanel else { return }
        canvasView?.commitActiveTextEditor()
        if !isAutoScrollPassThrough {
            isAutoScrollPassThrough = true
            overlayPanel.ignoresMouseEvents = true
            toolbarPanel?.setDimmedForActiveStroke(false)
        }
        // Watchdog in case 2 fingers touched down briefly without generating any scrollWheel event.
        scheduleResumeAfterScroll(delay: 0.26)
    }

    func handleDirectScrollWheel(_ event: NSEvent) {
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

    func endAutoScrollPassThrough() {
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

    func restorePreviousFrontAppIfNeeded() {
        if let previousFrontApp, !previousFrontApp.isTerminated {
            previousFrontApp.activate()
        }
    }
}
