import AppKit
import VesperCore

// MARK: - Multi-Pin Manager (with Restore-Last-Pin History)

@MainActor
final class PinnedSnipManager {
    private struct ClosedPinRecord {
        let image: NSImage
        let pngData: Data
        let frame: NSRect
        let originalSize: NSSize
        let zoomScale: CGFloat
        let alpha: CGFloat
    }

    private var pins: [UUID: PinnedSnipPanel] = [:]
    private var closedHistory: [ClosedPinRecord] = []
    private let maxClosedHistory = 15

    var onStateChanged: ((_ openCount: Int, _ closedCount: Int) -> Void)?
    var onAskHiyoriWithImage: ((ImageAttachment) -> Void)?

    var count: Int { pins.count }
    var closedHistoryCount: Int { closedHistory.count }
    var canRestoreLastClosed: Bool { !closedHistory.isEmpty }

    func addPin(image: NSImage, pngData: Data, screenRect: NSRect) {
        let panel = makePanel(
            image: image,
            pngData: pngData,
            screenRect: screenRect,
            originalSize: screenRect.size,
            zoomScale: 1.0,
            alpha: 1.0
        )
        pins[panel.pinID] = panel
        panel.presentWithPeelEffect()
        notifyStateChanged()
    }

    @discardableResult
    func restoreLastClosedPin() -> Bool {
        guard let record = closedHistory.popLast() else { return false }
        let panel = makePanel(
            image: record.image,
            pngData: record.pngData,
            screenRect: record.frame,
            originalSize: record.originalSize,
            zoomScale: record.zoomScale,
            alpha: record.alpha
        )
        pins[panel.pinID] = panel
        panel.presentWithPeelEffect(liftOffset: 0, targetAlpha: record.alpha)
        notifyStateChanged()
        return true
    }

    func closePin(id: UUID) {
        guard let panel = pins.removeValue(forKey: id) else { return }
        archiveClosedPanel(panel)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
            }
        })
        notifyStateChanged()
    }

    func closeAllPins() {
        let all = Array(pins.values)
        guard !all.isEmpty else { return }
        pins.removeAll()
        for panel in all {
            archiveClosedPanel(panel)
            panel.orderOut(nil)
        }
        notifyStateChanged()
    }

    private func archiveClosedPanel(_ panel: PinnedSnipPanel) {
        let record = ClosedPinRecord(
            image: panel.image,
            pngData: panel.pngData,
            frame: panel.frame,
            originalSize: panel.originalSize,
            zoomScale: panel.zoomScale,
            alpha: panel.alphaValue > 0.05 ? panel.alphaValue : 1.0
        )
        closedHistory.append(record)
        if closedHistory.count > maxClosedHistory {
            closedHistory.removeFirst(closedHistory.count - maxClosedHistory)
        }
    }

    private func makePanel(
        image: NSImage,
        pngData: Data,
        screenRect: NSRect,
        originalSize: NSSize,
        zoomScale: CGFloat,
        alpha: CGFloat
    ) -> PinnedSnipPanel {
        let panel = PinnedSnipPanel(
            image: image,
            pngData: pngData,
            screenRect: screenRect,
            originalSize: originalSize,
            initialZoomScale: zoomScale,
            initialAlpha: alpha
        )
        panel.onCloseRequested = { [weak self] id in
            self?.closePin(id: id)
        }
        panel.onCloseAllRequested = { [weak self] in
            self?.closeAllPins()
        }
        panel.onRestoreLastPinRequested = { [weak self] in
            self?.restoreLastClosedPin()
        }
        panel.hasClosedHistory = { [weak self] in
            self?.canRestoreLastClosed ?? false
        }
        panel.onAskHiyoriRequested = { [weak self] data, size in
            let attachment = ImageAttachment(
                data: data,
                mimeType: "image/png",
                pixelWidth: Int(size.width * 2),
                pixelHeight: Int(size.height * 2),
                label: "桌面贴图"
            )
            self?.onAskHiyoriWithImage?(attachment)
        }
        return panel
    }

    private func notifyStateChanged() {
        onStateChanged?(pins.count, closedHistory.count)
    }
}
