import AppKit
import CoreGraphics
import Foundation
import VesperCore

/// Zero-polling native macOS environment monitor built on `NSWorkspace` notifications and
/// on-demand `CGEventSource` / `CGWindowList` queries. Protects user flow (typing, fullscreen,
/// Do Not Disturb / Focus) and detects genuine sleep/screen-lock returns.
@MainActor
final class AmbientContextMonitor {
    private(set) var frontmostCategory: AmbientAppCategory = .other
    private(set) var frontmostBundleID: String = ""

    var onWakeReturn: ((TimeInterval) -> Void)?
    var onPeriodicCalmTick: (() -> Void)?

    private var sleepStartedAt: Date?
    private var calmTimer: Timer?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    init() {
        refreshFrontmostApp(NSWorkspace.shared.frontmostApplication)
        installObservers()
        startCalmTick()
    }

    deinit {
        for obs in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    func stop() {
        calmTimer?.invalidate()
        calmTimer = nil
    }

    /// Evaluates current flow-protection signals on demand with zero background polling.
    func currentFlowContext(isChatCardOpen: Bool) -> AmbientFlowContext {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let isTyping = keyIdle >= 0 && keyIdle < 12.0

        let anyInputType = CGEventType(rawValue: ~0)
        let idleSeconds: TimeInterval = anyInputType.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        } ?? 0

        return AmbientFlowContext(
            frontmostCategory: frontmostCategory,
            isTypingRecently: isTyping,
            isFullscreenAppActive: detectFullscreenFrontmostWindow(),
            isDoNotDisturbActive: detectFocusDoNotDisturb(),
            isChatCardOpen: isChatCardOpen,
            idleSeconds: max(0, idleSeconds)
        )
    }

    // MARK: - Event-Driven Workspace Observers

    private func installObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        let appObs = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.refreshFrontmostApp(app)
            }
        }

        let willSleepObs = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recordAwayStart()
            }
        }

        let screenSleepObs = nc.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recordAwayStart()
            }
        }

        let didWakeObs = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWakeEvent()
            }
        }

        let screenWakeObs = nc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWakeEvent()
            }
        }

        observers = [appObs, willSleepObs, screenSleepObs, didWakeObs, screenWakeObs]
    }

    private func startCalmTick() {
        // Gentle 60s cadence for periodic affective sync and optional calm-pause memory revisit.
        let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onPeriodicCalmTick?()
            }
        }
        timer.tolerance = 10.0
        RunLoop.main.add(timer, forMode: .common)
        calmTimer = timer
    }

    private func refreshFrontmostApp(_ app: NSRunningApplication?) {
        guard let app else { return }
        frontmostBundleID = app.bundleIdentifier ?? ""
        frontmostCategory = AmbientAppCategory.classify(
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName
        )
    }

    private func recordAwayStart() {
        if sleepStartedAt == nil {
            sleepStartedAt = Date()
        }
    }

    private func handleWakeEvent() {
        guard let started = sleepStartedAt else { return }
        sleepStartedAt = nil
        let awaySeconds = max(0, Date().timeIntervalSince(started))
        // Slight delay so the display finishes lighting up before evaluating a gentle greeting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            self?.onWakeReturn?(awaySeconds)
        }
    }

    // MARK: - On-Demand Flow Protection Checks

    private func detectFullscreenFrontmostWindow() -> Bool {
        let opts = NSApplication.shared.currentSystemPresentationOptions
        if opts.contains(.fullScreen) || opts.contains(.autoHideMenuBar) && opts.contains(.autoHideDock) {
            return true
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return false }
        let frontPID = frontApp.processIdentifier
        if frontApp.bundleIdentifier == Bundle.main.bundleIdentifier {
            return false
        }

        guard let screenFrame = NSScreen.main?.frame ?? NSScreen.screens.first?.frame,
              let windowList = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID
              ) as? [[String: Any]] else {
            return false
        }

        for info in windowList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == frontPID else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let w = boundsDict["Width"],
                  let h = boundsDict["Height"] else { continue }
            // Fullscreen macOS Space / video player covers >= 98% of full screen dimensions (including menu bar).
            if w >= screenFrame.width * 0.98 && h >= screenFrame.height * 0.98 {
                return true
            }
        }
        return false
    }

    /// Reads standard macOS Focus / Do Not Disturb local assertion state non-destructively.
    /// Gracefully returns `false` if unavailable so zero extra permissions are required.
    private func detectFocusDoNotDisturb() -> Bool {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["data"] as? [[String: Any]] else {
            return false
        }
        for entry in entries {
            if let records = entry["storeAssertionRecords"] as? [[String: Any]], !records.isEmpty {
                return true
            }
        }
        return false
    }
}
