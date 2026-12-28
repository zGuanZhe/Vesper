import AppKit
import SwiftUI
import VesperCore

// MARK: - Floating Desktop Snip Pin Panel (Always on Top, Scroll-Independent)

/// A lightweight, draggable, zoomable floating cutout pinned to the desktop above all apps.
/// Supports both standard click-drag AND zero-click trackpad double-tap-and-glide movement,
/// stays independent of page scrolling, and persists after the Screen Canvas closes.
@MainActor
final class PinnedSnipPanel: NSPanel {
    static let pinLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)

    let pinID = UUID()
    let image: NSImage
    let originalSize: NSSize
    let pngData: Data
    private(set) var zoomScale: CGFloat = 1.0
    private(set) var isAlwaysOnTop: Bool = true
    private var hoverOverlayView: NSHostingView<PinnedSnipHoverBar>?
    private var feedbackPillView: NSTextField?
    private var feedbackHideWorkItem: DispatchWorkItem?
    private var contentContainer: PinnedSnipContentView!

    var onCloseRequested: ((UUID) -> Void)?
    var onCloseAllRequested: (() -> Void)?
    var onRestoreLastPinRequested: (() -> Void)?
    var hasClosedHistory: (() -> Bool)?
    var onAskHiyoriRequested: ((Data, NSSize) -> Void)?

    init(
        image: NSImage,
        pngData: Data,
        screenRect: NSRect,
        originalSize: NSSize? = nil,
        initialZoomScale: CGFloat = 1.0,
        initialAlpha: CGFloat = 1.0
    ) {
        self.image = image
        self.originalSize = originalSize ?? screenRect.size
        self.pngData = pngData
        self.zoomScale = initialZoomScale

        super.init(
            contentRect: screenRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        alphaValue = initialAlpha
        level = Self.pinLevel
        hidesOnDeactivate = false
        // Handled explicitly in `PinnedSnipContentView` so both click-drag and zero-click
        // double-tap-and-glide work reliably without NSImageView/nonactivatingPanel interference.
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none

        let view = PinnedSnipContentView(frame: NSRect(origin: .zero, size: screenRect.size), image: image)
        view.onScrollZoom = { [weak self] deltaY in
            self?.adjustZoom(byScrollDelta: deltaY)
        }
        view.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.onCloseRequested?(self.pinID)
        }
        view.onHoverChanged = { [weak self] hovering in
            self?.setHoverBarVisible(hovering)
        }
        view.onBuildContextMenu = { [weak self] in
            self?.makeContextMenu() ?? NSMenu()
        }
        self.contentContainer = view

        let bar = PinnedSnipHoverBar(
            onCopy: { [weak self] in self?.copyImageToPasteboard() },
            onSave: { [weak self] in self?.savePinToDesktop() },
            onAskHiyori: { [weak self] in
                guard let self else { return }
                self.onAskHiyoriRequested?(self.pngData, self.originalSize)
            },
            onClose: { [weak self] in
                guard let self else { return }
                self.onCloseRequested?(self.pinID)
            }
        )
        let barHost = NSHostingView(rootView: bar)
        barHost.sizingOptions = [.intrinsicContentSize]
        barHost.alphaValue = 0
        barHost.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(barHost)
        NSLayoutConstraint.activate([
            barHost.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            barHost.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6)
        ])
        self.hoverOverlayView = barHost

        let badge = NSTextField(labelWithString: "")
        badge.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        badge.textColor = .white
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.08, blue: 0.24, alpha: 0.86).cgColor
        badge.layer?.cornerRadius = 11
        badge.layer?.cornerCurve = .continuous
        badge.alphaValue = 0
        badge.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            badge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            badge.heightAnchor.constraint(equalToConstant: 22)
        ])
        self.feedbackPillView = badge

        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape closes focused pin
            onCloseRequested?(pinID)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.contains(.command) {
            if chars == "c" {
                copyImageToPasteboard()
                return
            }
            if chars == "s" {
                savePinToDesktop()
                return
            }
        }
        if chars == "0" {
            resetZoom()
            return
        }
        super.keyDown(with: event)
    }

    /// Presents the pin with a crisp tactile "peel off the page" pop animation.
    func presentWithPeelEffect(liftOffset: CGFloat = 4, targetAlpha: CGFloat = 1.0) {
        alphaValue = 0.0
        let finalFrame = frame
        let liftedFrame = finalFrame.offsetBy(dx: 0, dy: liftOffset)
        setFrame(finalFrame, display: true)
        orderFrontRegardless()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            animator().alphaValue = targetAlpha
            animator().setFrame(liftedFrame, display: true)
        }
    }

    func adjustZoom(byScrollDelta deltaY: CGFloat) {
        let factor: CGFloat = 1.0 + deltaY * 0.008
        let clampedScale = min(max(zoomScale * factor, 0.35), 2.5)
        applyZoomScale(clampedScale)
    }

    func resetZoom() {
        applyZoomScale(1.0)
    }

    private func applyZoomScale(_ newScale: CGFloat) {
        guard abs(newScale - zoomScale) > 0.004 else { return }
        zoomScale = newScale
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let newW = max(60, (originalSize.width * zoomScale).rounded())
        let newH = max(40, (originalSize.height * zoomScale).rounded())
        let newFrame = NSRect(
            x: (center.x - newW * 0.5).rounded(),
            y: (center.y - newH * 0.5).rounded(),
            width: newW,
            height: newH
        )
        setFrame(newFrame, display: true)
    }

    private func setHoverBarVisible(_ visible: Bool) {
        guard let bar = hoverOverlayView else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            bar.animator().alphaValue = visible ? 1.0 : 0.0
        }
    }

    @objc private func copyImageToPasteboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        showBriefFeedback("  已复制  ")
    }

    @objc private func savePinToDesktop() {
        let dir = ScreenOCRService.effectiveScreenshotDirectory(
            customDirectory: SettingsStore.shared.settings.canvasSnapshotDirectory
        )
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = "Vesper贴图_\(formatter.string(from: Date()))"
        var url = dir.appendingPathComponent("\(baseName).png")
        var idx = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(baseName)_\(idx).png")
            idx += 1
        }
        try? pngData.write(to: url, options: .atomic)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        showBriefFeedback("  已保存贴图  ")
    }

    @objc private func handleToggleAlwaysOnTop() {
        isAlwaysOnTop.toggle()
        level = isAlwaysOnTop ? Self.pinLevel : .normal
        showBriefFeedback(isAlwaysOnTop ? "  已置顶悬浮  " : "  已取消置顶  ")
    }

    private func showBriefFeedback(_ text: String) {
        guard let badge = feedbackPillView else { return }
        feedbackHideWorkItem?.cancel()
        badge.stringValue = text
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            badge.animator().alphaValue = 1.0
        }
        let item = DispatchWorkItem { [weak badge] in
            MainActor.assumeIsolated {
                guard let badge else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    badge.animator().alphaValue = 0.0
                }
            }
        }
        feedbackHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: item)
    }

    @objc private func handleAskHiyori() {
        onAskHiyoriRequested?(pngData, originalSize)
    }

    @objc private func handleResetZoom() {
        resetZoom()
    }

    @objc private func handleSetOpacity(_ sender: NSMenuItem) {
        guard let val = sender.representedObject as? CGFloat else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            animator().alphaValue = val
        }
    }

    @objc private func handleRestoreLastPin() {
        onRestoreLastPinRequested?()
    }

    @objc private func handleCloseSelf() {
        onCloseRequested?(pinID)
    }

    @objc private func handleCloseAll() {
        onCloseAllRequested?()
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "复制贴图 (⌘C)", action: #selector(copyImageToPasteboard), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let saveItem = NSMenuItem(title: "保存贴图到桌面 (⌘S)", action: #selector(savePinToDesktop), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)

        let askItem = NSMenuItem(title: "发给 Hiyori 解读", action: #selector(handleAskHiyori), keyEquivalent: "")
        askItem.target = self
        menu.addItem(askItem)

        menu.addItem(.separator())

        let resetItem = NSMenuItem(title: "还原原始尺寸 (0)", action: #selector(handleResetZoom), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let topItem = NSMenuItem(title: "始终置顶悬浮", action: #selector(handleToggleAlwaysOnTop), keyEquivalent: "")
        topItem.target = self
        topItem.state = isAlwaysOnTop ? .on : .off
        menu.addItem(topItem)

        let opacityParent = NSMenuItem(title: "不透明度", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for (title, alpha) in [("100%", CGFloat(1.0)), ("85%", CGFloat(0.85)), ("65%", CGFloat(0.65))] {
            let item = NSMenuItem(title: title, action: #selector(handleSetOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = alpha
            item.state = abs(alphaValue - alpha) < 0.05 ? .on : .off
            opacityMenu.addItem(item)
        }
        opacityParent.submenu = opacityMenu
        menu.addItem(opacityParent)

        menu.addItem(.separator())

        if hasClosedHistory?() == true {
            let restoreItem = NSMenuItem(title: "恢复上次关闭的贴图", action: #selector(handleRestoreLastPin), keyEquivalent: "")
            restoreItem.target = self
            menu.addItem(restoreItem)
        }

        let closeItem = NSMenuItem(title: "关闭此贴图（双击）", action: #selector(handleCloseSelf), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        let closeAllItem = NSMenuItem(title: "关闭全部贴图", action: #selector(handleCloseAll), keyEquivalent: "")
        closeAllItem.target = self
        menu.addItem(closeAllItem)

        return menu
    }
}

// MARK: - Pin Content View (Direct Image Drawing + Click-Drag & Double-Tap-Glide Drag)

@MainActor
private final class PinnedSnipContentView: NSView {
    private let image: NSImage
    private var trackingArea: NSTrackingArea?

    // Standard click-drag state
    private var mouseDragStartScreenPoint: NSPoint?
    private var mouseDragStartWindowOrigin: NSPoint?
    private var didMoveDuringMousePress = false

    // Zero-click trackpad double-tap-and-glide drag state
    private var touchDragFSM = TrackpadInkStateMachine()
    private var touchDragStartScreenPoint: NSPoint?
    private var touchDragStartWindowOrigin: NSPoint?
    private var didMoveDuringTouchDrag = false

    var onScrollZoom: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?

    init(frame frameRect: NSRect, image: NSImage) {
        self.image = image
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor(calibratedRed: 0.78, green: 0.66, blue: 1.0, alpha: 0.62).cgColor
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.borderColor = NSColor(calibratedRed: 0.84, green: 0.72, blue: 1.0, alpha: 0.92).cgColor
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        layer?.borderColor = NSColor(calibratedRed: 0.78, green: 0.66, blue: 1.0, alpha: 0.56).cgColor
        onHoverChanged?(false)
    }

    // MARK: - Click-Drag & Double-Click

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        mouseDragStartScreenPoint = NSEvent.mouseLocation
        mouseDragStartWindowOrigin = window.frame.origin
        didMoveDuringMousePress = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startMouse = mouseDragStartScreenPoint,
              let startOrigin = mouseDragStartWindowOrigin else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - startMouse.x
        let dy = current.y - startMouse.y
        if hypot(dx, dy) > 2.0 {
            didMoveDuringMousePress = true
        }
        window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        let wasStationary = !didMoveDuringMousePress
        mouseDragStartScreenPoint = nil
        mouseDragStartWindowOrigin = nil
        didMoveDuringMousePress = false

        // Close on clean stationary double-click (never triggers after dragging or touch-dragging)
        if wasStationary && event.clickCount == 2 && !didMoveDuringTouchDrag && touchDragStartScreenPoint == nil {
            onDoubleClick?()
        }
        didMoveDuringTouchDrag = false
    }

    // MARK: - Zero-Click Trackpad Double-Tap-and-Glide Drag

    override func touchesBegan(with event: NSEvent) {
        let touching = event.touches(matching: .touching, in: self)
        let norm = touching.first?.normalizedPosition
        let screenPt = NSEvent.mouseLocation
        let action = touchDragFSM.handleTouchesBegan(
            activeTouchCount: touching.count,
            normalizedPoint: norm,
            cursorPoint: screenPt,
            timestamp: event.timestamp
        )
        applyTouchDragAction(action)
    }

    override func touchesMoved(with event: NSEvent) {
        let touching = event.touches(matching: .touching, in: self)
        let norm = touching.first?.normalizedPosition
        let screenPt = NSEvent.mouseLocation
        let action = touchDragFSM.handleTouchesMoved(
            activeTouchCount: touching.count,
            normalizedPoint: norm,
            cursorPoint: screenPt,
            timestamp: event.timestamp
        )
        applyTouchDragAction(action)
    }

    override func touchesEnded(with event: NSEvent) {
        let remaining = event.touches(matching: .touching, in: self)
        let ended = event.touches(matching: .ended, in: self)
        let lastNorm = ended.first?.normalizedPosition ?? remaining.first?.normalizedPosition
        let action = touchDragFSM.handleTouchesEnded(
            remainingTouchCount: remaining.count,
            lastNormalizedPoint: lastNorm,
            timestamp: event.timestamp
        )
        applyTouchDragAction(action)
    }

    override func touchesCancelled(with event: NSEvent) {
        let action = touchDragFSM.handleTouchesCancelled()
        applyTouchDragAction(action)
    }

    override func mouseMoved(with event: NSEvent) {
        let screenPt = NSEvent.mouseLocation
        let action = touchDragFSM.handleMouseMoved(cursorPoint: screenPt, timestamp: event.timestamp)
        applyTouchDragAction(action)
    }

    private func applyTouchDragAction(_ action: TrackpadInkAction) {
        switch action {
        case .beginStroke(let pt, _):
            guard let window else { return }
            touchDragStartScreenPoint = pt
            touchDragStartWindowOrigin = window.frame.origin
            didMoveDuringTouchDrag = false
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        case .extendStroke(let pt, _):
            guard let window,
                  let startPt = touchDragStartScreenPoint,
                  let startOrigin = touchDragStartWindowOrigin else { return }
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            if hypot(dx, dy) > 3.0 {
                didMoveDuringTouchDrag = true
            }
            window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
        case .endStroke, .cancelStroke:
            touchDragStartScreenPoint = nil
            touchDragStartWindowOrigin = nil
        case .none:
            break
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.45 : event.scrollingDeltaY * 4.0
        guard abs(delta) > 0.05 else { return }
        onScrollZoom?(delta)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildContextMenu?()
    }
}

// MARK: - Hover Micro Action Pill

private struct PinnedSnipHoverBar: View {
    let onCopy: () -> Void
    let onSave: () -> Void
    let onAskHiyori: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 3) {
            pinActionButton("doc.on.doc", help: "复制贴图 (⌘C)", action: onCopy)
            pinActionButton("square.and.arrow.down", help: "保存到桌面 (⌘S)", action: onSave)
            pinActionButton("sparkles", help: "发给 Hiyori 解读", tint: GlassTokens.softLilac, action: onAskHiyori)
            pinActionButton("xmark", help: "关闭贴图（或双击）", action: onClose)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3.5)
        .background(Color(red: 0.08, green: 0.06, blue: 0.15).opacity(0.76), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
        }
    }

    private func pinActionButton(
        _ symbol: String,
        help: String,
        tint: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint.opacity(0.92))
                .frame(width: 20, height: 20)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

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
