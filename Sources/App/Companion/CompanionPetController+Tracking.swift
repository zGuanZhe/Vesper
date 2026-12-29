import AppKit
import Foundation
import QuartzCore
import WebKit
import VesperCore

extension CompanionPetController {
    // MARK: - Fixed Bottom-Left Corner & Hover Auto-Hide

    func bottomLeftCornerRect() -> NSRect {
        let scale = min(max(settingsStore.settings.companionScale, 0.7), 1.5)
        let size = CGSize(
            width: round(Self.baseSize.width * scale),
            height: round(Self.baseSize.height * scale)
        )
        // Use true screen.frame bottom-left corner (matching AIRI's corner dock baseline).
        let screen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main ?? NSScreen.screens.first
        let fullFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: fullFrame.minX - 6, y: fullFrame.minY, width: size.width, height: size.height)
    }

    func startMouseTracking() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleMouseEvent()
                }
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.handleMouseEvent()
                return event
            }
        }
        if idlePushTimer == nil {
            // Lightweight 5s coalesced timer for idle-tier updates & fallback proximity check (0 stationary mouse polling).
            let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleIdleTick()
                }
            }
            timer.tolerance = 1.5
            RunLoop.main.add(timer, forMode: .common)
            idlePushTimer = timer
        }
        handleMouseActivity(force: true)
    }

    func stopMouseTracking() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        idlePushTimer?.invalidate()
        idlePushTimer = nil
        hasSentGaze = false
    }

    func syncStagePauseState() {
        guard isStageBooted, let webView = panel?.webView else { return }
        let shouldPause = isStageEffectivelyPaused
        webView.evaluateJavaScript(
            "window.vesperPet?.setPaused(\(shouldPause ? "true" : "false"));",
            completionHandler: nil
        )
    }

    private func handleMouseEvent() {
        let now = CACurrentMediaTime()
        // Coalesce high-frequency trackpad/mouse events to ~18Hz while keeping proximity fade instant.
        guard now - lastMouseProcessTime >= 0.055 else {
            updateProximityFade(for: NSEvent.mouseLocation)
            return
        }
        lastMouseProcessTime = now
        handleMouseActivity(force: false)
    }

    private func handleIdleTick() {
        guard let panel, panel.isVisible, !isDisplayAsleep, !isScreenLocked else { return }
        let mouse = NSEvent.mouseLocation
        updateProximityFade(for: mouse)
        guard isLoaded, !isFadedForMouse else { return }

        let now = CACurrentMediaTime()
        lastIdlePushTime = now
        let anyInputType = CGEventType(rawValue: ~0)
        let osIdle = anyInputType.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        } ?? .greatestFiniteMagnitude
        let localIdle = max(0, now - lastLocalActivityTime)
        let idle = min(osIdle, localIdle)
        panel.webView.evaluateJavaScript(
            String(format: "window.vesperPet?.setIdleSeconds(%.1f);", idle),
            completionHandler: nil
        )
    }

    private func handleMouseActivity(force: Bool) {
        guard let panel, panel.isVisible, !isDisplayAsleep, !isScreenLocked else { return }

        let mouse = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        let mouseMoved = abs(mouse.x - lastMouseLocation.x) > 1.0 || abs(mouse.y - lastMouseLocation.y) > 1.0
        if mouseMoved || force {
            lastMouseLocation = mouse
            lastLocalActivityTime = now
        }
        updateProximityFade(for: mouse)

        guard isLoaded, !isFadedForMouse else { return }
        guard mouseMoved || force || !hasSentGaze else { return }

        let screenFrame = panel.screen?.frame
            ?? NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame
            ?? NSScreen.main?.frame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let offset = min(max(settingsStore.settings.companionVerticalOffset, 0.0), 0.40)
        let headCenter = CGPoint(
            x: panel.frame.midX,
            y: panel.frame.minY + panel.frame.height * max(0.32, 0.68 - offset * 0.55)
        )

        // Asymmetric full-screen normalization around the bottom-left corner so head & eye
        // tracking sweeps smoothly across the entire display instead of saturating early.
        let dx = mouse.x - headCenter.x
        let dy = mouse.y - headCenter.y
        let spanLeft = max(160.0, headCenter.x - screenFrame.minX)
        let spanRight = max(460.0, (screenFrame.maxX - headCenter.x) * 0.85)
        let spanDown = max(140.0, headCenter.y - screenFrame.minY)
        let spanUp = max(380.0, (screenFrame.maxY - headCenter.y) * 0.85)

        let nx = max(-1.0, min(1.0, dx >= 0 ? (dx / spanRight) : (dx / spanLeft)))
        let ny = max(-1.0, min(1.0, dy >= 0 ? (dy / spanUp) : (dy / spanDown)))

        if hasSentGaze,
           abs(nx - lastSentGaze.x) < 0.004,
           abs(ny - lastSentGaze.y) < 0.004 {
            return
        }
        lastSentGaze = CGPoint(x: nx, y: ny)
        hasSentGaze = true

        panel.webView.evaluateJavaScript(
            String(format: "window.vesperPet?.setGaze(%.3f, %.3f);", nx, ny),
            completionHandler: nil
        )
    }

    func updateProximityFade(for mouse: NSPoint) {
        guard let panel, panel.isVisible else { return }
        let proximityZone = panel.frame.insetBy(dx: -16, dy: -16)
        let shouldFade = !isChatOpen && !isWhisperVisible && proximityZone.contains(mouse)
        guard shouldFade != isFadedForMouse else { return }
        isFadedForMouse = shouldFade
        syncStagePauseState()

        let targetAlpha: CGFloat = shouldFade ? 0.0 : 1.0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.alphaValue = targetAlpha
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = shouldFade ? 0.16 : 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = targetAlpha
        }
    }
}

// MARK: - WKScriptMessageHandler Bridge

extension CompanionPetController: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            let expressions = body["expressions"] as? [String] ?? []
            let errMsg = body["message"] as? String ?? ""

            switch type {
            case "booted":
                self.isStageBooted = true
                if let relPath = self.activeModelRelativeSettingsPath {
                    self.triggerModelLoad(relativePath: relPath)
                }
            case "ready":
                self.isLoaded = true
                self.availableExpressions = expressions
                self.applyVerticalOffset(self.settingsStore.settings.companionVerticalOffset)
                self.applyHeadFollowStrength(self.settingsStore.settings.companionHeadFollowStrength)
                self.applyAccessory(self.settingsStore.settings.companionAccessory)
                self.applyOutfit(self.settingsStore.settings.companionOutfit, celebrate: false)
                if let baseline = self.pendingAffectiveBaseline {
                    self.applyAffectiveBaseline(baseline)
                }
                let folderName = self.activeModelDirectoryURL.lastPathComponent
                self.statusMessage = "已加载：\(folderName)（\(expressions.count) 个表情）"
            case "error":
                self.isLoaded = false
                self.statusMessage = "模型加载失败：\(errMsg)"
            default:
                break
            }
        }
    }
}

final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: (any WKScriptMessageHandler)?
    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

final class ModelDirBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: URL

    init(initial: URL) {
        self.storage = initial
    }

    var current: URL {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}
