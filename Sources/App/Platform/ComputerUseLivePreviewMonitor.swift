import AppKit
import CoreGraphics
import Foundation
import Observation
@preconcurrency import ScreenCaptureKit

/// Streams Codex++'s live Computer Use PiP screen feed (`~/.codex-session-delete/cu/pip-frame.jpg`
/// + `activity.json`), step screenshot captures (`media_0.jpg`), and native-app `ScreenCaptureKit`
/// window thumbnails straight into Vesper's conversation card with zero idle overhead.
@Observable
@MainActor
final class ComputerUseLivePreviewMonitor {
    private static let cuDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex-session-delete/cu", isDirectory: true)

    private static var pipFrameURL: URL {
        cuDirectory.appendingPathComponent("pip-frame.jpg")
    }

    private static var activityURL: URL {
        cuDirectory.appendingPathComponent("activity.json")
    }

    var latestFrame: NSImage?
    var targetAppName: String?
    var targetBundleID: String?
    var targetPID: pid_t?
    var isActiveSession: Bool = false
    var lastFrameAt: Date?

    private var dirFD: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var pollTimer: Timer?
    private var captureTask: Task<Void, Never>?
    private var sessionStartedAt: Date = .distantPast
    private var lastLoadedPipMTime: Date = .distantPast
    private var lastLoadedPath: String?
    private var isCapturingWindow = false

    func startSession() {
        stop()
        isActiveSession = true
        sessionStartedAt = Date()
        lastLoadedPipMTime = .distantPast
        lastLoadedPath = nil
        latestFrame = nil
        targetAppName = nil
        targetBundleID = nil
        targetPID = nil
        lastFrameAt = nil

        installDirectoryWatcher()
        refreshFromDisk()

        // Light fallback tick (0.55s) while a CU turn is active: catches in-place overwrites of
        // pip-frame.jpg and drives ScreenCaptureKit thumbnails for native apps without pip-frame.jpg.
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleActiveTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    /// Keeps the last captured frame visible for review after a turn finishes, while halting all
    /// filesystem watchers and ScreenCaptureKit polling immediately.
    func finishSessionKeepingLastFrame() {
        isActiveSession = false
        tearDownWatchers()
    }

    func stop() {
        isActiveSession = false
        tearDownWatchers()
    }

    func clear() {
        stop()
        latestFrame = nil
        targetAppName = nil
        targetBundleID = nil
        targetPID = nil
        lastFrameAt = nil
        lastLoadedPath = nil
    }

    /// Feeds an offloaded `media_0.jpg` path directly from `AntigravityStreamParser` when a tool step
    /// produces or reads a screenshot.
    func ingestScreenshotFile(at path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastLoadedPath else { return }
        guard FileManager.default.fileExists(atPath: trimmed) else { return }
        lastLoadedPath = trimmed
        let url = URL(fileURLWithPath: trimmed)
        decodeImageAsync(from: url)
    }

    func activateTargetApp() {
        if let pid = targetPID, pid > 0,
           let app = NSRunningApplication(processIdentifier: pid),
           !app.isTerminated {
            app.activate(options: [.activateAllWindows])
            return
        }
        if let bundleID = targetBundleID, !bundleID.isEmpty,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate(options: [.activateAllWindows])
            return
        }
        // Browser fallback: if pip-frame.jpg came from Chrome/Codex browser without PID in activity.json.
        if let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first {
            chrome.activate(options: [.activateAllWindows])
        }
    }

    // MARK: - Private

    private func tearDownWatchers() {
        pollTimer?.invalidate()
        pollTimer = nil
        captureTask?.cancel()
        captureTask = nil
        dirSource?.cancel()
        dirSource = nil
        dirFD = -1
        isCapturingWindow = false
    }

    private func installDirectoryWatcher() {
        let path = Self.cuDirectory.path
        guard FileManager.default.fileExists(atPath: path) else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshFromDisk()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        dirSource = source
    }

    private func handleActiveTick() {
        guard isActiveSession else { return }
        refreshFromDisk()

        // If Codex++ is operating a native app (active PID) and pip-frame.jpg isn't actively updating,
        // stream a crisp ScreenCaptureKit thumbnail of that app's window straight into the card.
        if let pid = targetPID, pid > 0,
           pid != ProcessInfo.processInfo.processIdentifier {
            let pipAge = lastFrameAt.map { Date().timeIntervalSince($0) } ?? .infinity
            if pipAge > 1.1 && !isCapturingWindow {
                captureNativeAppWindow(pid: pid)
            }
        }
    }

    private func refreshFromDisk() {
        readActivityMetadata()

        let url = Self.pipFrameURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return
        }
        // Only surface frames produced during this active CU session (avoid stale frames from earlier runs).
        guard mtime >= sessionStartedAt.addingTimeInterval(-1.5) else { return }
        guard mtime > lastLoadedPipMTime else { return }
        lastLoadedPipMTime = mtime
        decodeImageAsync(from: url)
    }

    private func readActivityMetadata() {
        guard let data = try? Data(contentsOf: Self.activityURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let event = (json["event"] as? String ?? "").lowercased()
        let appName = (json["appName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundleID = (json["bundleId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pidVal = json["pid"] as? Int ?? 0

        if event == "end" {
            // Preserve display label if we already have a frame, but stop native ScreenCaptureKit polling.
            targetPID = nil
            return
        }
        if !appName.isEmpty { targetAppName = appName }
        if !bundleID.isEmpty { targetBundleID = bundleID }
        if pidVal > 0 { targetPID = pid_t(pidVal) }
    }

    private func decodeImageAsync(from url: URL) {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  !data.isEmpty,
                  let image = NSImage(data: data) else {
                return
            }
            await MainActor.run {
                guard let self else { return }
                self.latestFrame = image
                self.lastFrameAt = Date()
            }
        }
    }

    private func captureNativeAppWindow(pid: pid_t) {
        isCapturingWindow = true
        captureTask?.cancel()
        captureTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isCapturingWindow = false
                }
            }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard !Task.isCancelled else { return }
                let candidates = content.windows.filter { win in
                    win.owningApplication?.processID == pid
                        && win.frame.width >= 120
                        && win.frame.height >= 90
                        && win.windowLayer == 0
                }
                guard let targetWindow = candidates.first else { return }

                let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
                let cfg = SCStreamConfiguration()
                let aspect = targetWindow.frame.width / max(targetWindow.frame.height, 1)
                let outW = min(960, max(480, Int(targetWindow.frame.width)))
                cfg.width = outW
                cfg.height = max(240, Int(Double(outW) / max(Double(aspect), 0.4)))
                cfg.showsCursor = true
                cfg.scalesToFit = true

                let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                guard !Task.isCancelled else { return }
                let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                await MainActor.run {
                    guard let self, self.isActiveSession else { return }
                    self.latestFrame = nsImage
                    self.lastFrameAt = Date()
                }
            } catch {
                // Silent fallback: ScreenCaptureKit may decline if window is minimized or TCC isn't granted.
            }
        }
    }
}
