import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import WebKit
import VesperCore

/// Coordinates the bottom-left docked Live2D companion window, mouse-proximity auto-hide
/// (paused while any Vesper chat card is open), global gaze tracking, and real-time lip-sync/expressions.
@Observable
@MainActor
final class CompanionPetController: NSObject {
    static let baseSize = CGSize(width: 248, height: 288)

    let settingsStore: SettingsStore

    var isLoaded: Bool = false
    var availableExpressions: [String] = []
    var statusMessage: String = "准备加载桌面伴侣…"

    var onCompanionMoved: ((NSRect) -> Void)?
    var onTapCompanion: (() -> Void)?

    @ObservationIgnored var panel: CompanionPetPanel?
    @ObservationIgnored var schemeHandler: CompanionSchemeHandler?
    @ObservationIgnored var modelDirBox: ModelDirBox?
    @ObservationIgnored var isStageBooted = false
    @ObservationIgnored var activeModelRelativeSettingsPath: String?
    @ObservationIgnored var idlePushTimer: Timer?
    @ObservationIgnored var globalMouseMonitor: Any?
    @ObservationIgnored var localMouseMonitor: Any?
    @ObservationIgnored var lastMouseProcessTime: CFTimeInterval = 0
    @ObservationIgnored var lastSentGaze: CGPoint = .zero
    @ObservationIgnored var lastMouseLocation: NSPoint = .zero
    @ObservationIgnored var lastLocalActivityTime: CFTimeInterval = CACurrentMediaTime()
    @ObservationIgnored var hasSentGaze: Bool = false
    @ObservationIgnored var lastIdlePushTime: CFTimeInterval = 0
    @ObservationIgnored var recentReplyBuffer: String = ""
    @ObservationIgnored var explicitMoodSeenInTurn: Bool = false
    @ObservationIgnored var lastInferredMood: CompanionMood?
    @ObservationIgnored var speechVisemeParser = CompanionSpeechVisemeParser()
    @ObservationIgnored var pendingAffectiveBaseline: AffectiveLive2DBaseline?
    @ObservationIgnored var activeModelDirectoryURL: URL
    @ObservationIgnored var isChatOpen: Bool = false
    @ObservationIgnored var isWhisperVisible: Bool = false
    @ObservationIgnored var isFadedForMouse: Bool = false
    @ObservationIgnored var isDisplayAsleep: Bool = false
    @ObservationIgnored var isScreenLocked: Bool = false
    @ObservationIgnored var isPanelOccluded: Bool = false
    @ObservationIgnored private nonisolated(unsafe) var screenObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var screenSleepObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var screenWakeObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var screenLockObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var screenUnlockObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var occlusionObserver: NSObjectProtocol?

    init(settingsStore: SettingsStore = .shared) {
        self.settingsStore = settingsStore
        self.activeModelDirectoryURL = Self.resolveModelDirectory(from: settingsStore.settings)
        super.init()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repositionToBottomLeft()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDisplayAsleep = false
                self?.syncStagePauseState()
                self?.nudge("wake")
            }
        }

        screenSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDisplayAsleep = true
                self?.syncStagePauseState()
            }
        }

        screenWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDisplayAsleep = false
                self?.syncStagePauseState()
            }
        }

        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenLocked = true
                self?.syncStagePauseState()
            }
        }

        screenUnlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenLocked = false
                self?.syncStagePauseState()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let screenSleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(screenSleepObserver)
        }
        if let screenWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(screenWakeObserver)
        }
        if let screenLockObserver {
            DistributedNotificationCenter.default().removeObserver(screenLockObserver)
        }
        if let screenUnlockObserver {
            DistributedNotificationCenter.default().removeObserver(screenUnlockObserver)
        }
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var currentFrame: NSRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    /// Head-top anchor rectangle at the bottom-left corner so ⌥A and ⌥S cards always open
    /// directly above Hiyori's hair even across Spaces or before the panel finishes showing.
    var headAnchorFrame: NSRect {
        let frame = currentFrame ?? bottomLeftCornerRect()
        let baseOffset = min(max(settingsStore.settings.companionVerticalOffset, 0.0), 0.40)
        let effectiveOffset = settingsStore.settings.companionAccessory == .santaHat
            ? max(0.04, baseOffset - 0.08)
            : baseOffset
        let topInset = frame.height * effectiveOffset + 6
        return NSRect(
            x: frame.origin.x + 12,
            y: frame.origin.y,
            width: frame.width,
            height: max(60, frame.height - topInset)
        )
    }

    // MARK: - Paths

    static var companionRootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Vesper/Companion", isDirectory: true)
    }

    static var runtimeDirectory: URL {
        companionRootDirectory.appendingPathComponent("runtime", isDirectory: true)
    }

    static var accessoriesDirectory: URL {
        companionRootDirectory.appendingPathComponent("accessories", isDirectory: true)
    }

    static var outfitsDirectory: URL {
        companionRootDirectory.appendingPathComponent("outfits", isDirectory: true)
    }

    static var modelsRootDirectory: URL {
        companionRootDirectory.appendingPathComponent("models", isDirectory: true)
    }

    static var defaultHiyoriDirectory: URL {
        modelsRootDirectory.appendingPathComponent("hiyori", isDirectory: true)
    }

    static func resolveModelDirectory(from settings: AppSettings) -> URL {
        let custom = settings.companionModelDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            let url = URL(fileURLWithPath: custom, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return defaultHiyoriDirectory
    }

    // MARK: - Lifecycle

    func syncWithSettings() {
        if settingsStore.settings.companionEnabled {
            show()
        } else {
            hide()
        }
    }

    func setChatVisible(_ open: Bool) {
        isChatOpen = open
        updateProximityFade(for: NSEvent.mouseLocation)
    }

    /// While a whisper bubble is active, keep Hiyori visible and allow a single click on her
    /// to gently dismiss the reminder bubble; restore full click-through as soon as it closes.
    func setWhisperVisible(_ visible: Bool) {
        isWhisperVisible = visible
        panel?.setTapToDismissActive(visible)
        updateProximityFade(for: NSEvent.mouseLocation)
    }

    func show() {
        activeModelDirectoryURL = Self.resolveModelDirectory(from: settingsStore.settings)

        let missingRuntime = ["live2dcubismcore.min.js", "pixi.min.js", "cubism4.min.js"].filter {
            !FileManager.default.fileExists(atPath: Self.runtimeDirectory.appendingPathComponent($0).path)
        }
        guard missingRuntime.isEmpty else {
            statusMessage = "缺少 Live2D 运行时文件：\(missingRuntime.joined(separator: ", "))"
            return
        }

        guard let modelRelPath = findModelSettingsRelativePath(in: activeModelDirectoryURL) else {
            statusMessage = "未找到 Live2D 模型（.model3.json），请在设置中导入 .zip 模型包。"
            return
        }
        activeModelRelativeSettingsPath = modelRelPath

        let panel = ensurePanel()
        panel.setFrame(bottomLeftCornerRect(), display: true)
        panel.orderFront(nil)
        syncStagePauseState()
        startMouseTracking()
        updateProximityFade(for: NSEvent.mouseLocation)

        if isStageBooted && !isLoaded, let relPath = activeModelRelativeSettingsPath {
            triggerModelLoad(relativePath: relPath)
        }
    }

    func hide() {
        stopMouseTracking()
        panel?.orderOut(nil)
        syncStagePauseState()
    }

    func toggleVisibility() {
        settingsStore.settings.companionEnabled.toggle()
        syncWithSettings()
    }

    func applyScale(_ scale: Double) {
        _ = scale
        repositionToBottomLeft()
    }

    func applyVerticalOffset(_ offset: Double) {
        let clamped = min(max(offset, 0.0), 0.40)
        if let webView = panel?.webView {
            webView.evaluateJavaScript(
                String(format: "window.vesperPet?.setVerticalOffset(%.4f);", clamped),
                completionHandler: nil
            )
        }
        if let panel, panel.isVisible {
            onCompanionMoved?(headAnchorFrame)
        }
    }

    func applyHeadFollowStrength(_ strength: Double) {
        let clamped = min(max(strength, 0.0), 1.5)
        if let webView = panel?.webView {
            webView.evaluateJavaScript(
                String(format: "window.vesperPet?.setHeadFollowStrength(%.4f);", clamped),
                completionHandler: nil
            )
        }
    }

    func applyAccessory(_ accessory: CompanionAccessory) {
        if let webView = panel?.webView {
            webView.evaluateJavaScript(
                "window.vesperPet?.setAccessory('\(accessory.rawValue)');",
                completionHandler: nil
            )
        }
        if let panel, panel.isVisible {
            onCompanionMoved?(headAnchorFrame)
        }
    }

    func applyOutfit(_ outfit: CompanionOutfit, celebrate: Bool = false) {
        if let webView = panel?.webView {
            webView.evaluateJavaScript(
                "window.vesperPet?.setOutfit('\(outfit.rawValue)', \(celebrate ? "true" : "false"));",
                completionHandler: nil
            )
        }
    }

    func openOutfitsFolder() {
        try? FileManager.default.createDirectory(at: Self.outfitsDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.outfitsDirectory)
    }

    var isStageEffectivelyPaused: Bool {
        isDisplayAsleep || isScreenLocked || isPanelOccluded || !(panel?.isVisible ?? false) || isFadedForMouse
    }

    func setMusicRhythm(_ frame: MusicRhythmFrame, intensity: Double) {
        guard isLoaded, let webView = panel?.webView else { return }
        if frame.isActive && isStageEffectivelyPaused { return }
        let clampedIntensity = min(max(intensity, 0.3), 1.6)
        webView.evaluateJavaScript(
            String(
                format: "window.vesperPet?.setMusicRhythm(%.3f, %.1f, %d, %@, %.2f, %.3f, %.3f, %.3f);",
                frame.energy,
                frame.estimatedBPM,
                frame.beatSerial,
                frame.isActive ? "true" : "false",
                clampedIntensity,
                frame.tempoNorm,
                frame.punchiness,
                frame.beatStrength
            ),
            completionHandler: nil
        )
    }

    func repositionToBottomLeft() {
        guard let panel else { return }
        let target = bottomLeftCornerRect()
        panel.setFrame(target, display: true)
        if panel.isVisible {
            onCompanionMoved?(headAnchorFrame)
        }
    }

    func resetToDefaultHiyoriModel() {
        settingsStore.settings.companionModelDirectory = ""
        reloadModelFromSettings()
    }

    func reloadModelFromSettings() {
        activeModelDirectoryURL = Self.resolveModelDirectory(from: settingsStore.settings)
        guard let relPath = findModelSettingsRelativePath(in: activeModelDirectoryURL) else {
            statusMessage = "未找到可用的 .model3.json 模型文件。"
            isLoaded = false
            return
        }
        activeModelRelativeSettingsPath = relPath
        isLoaded = false
        if settingsStore.settings.companionEnabled {
            if panel == nil {
                show()
            } else if isStageBooted {
                triggerModelLoad(relativePath: relPath)
            }
        }
    }

    func importLive2DZipInteractively() {
        let openPanel = NSOpenPanel()
        openPanel.title = "导入 Live2D 模型包（.zip）"
        openPanel.message = "选择包含 .model3.json 与贴图的 Live2D .zip 压缩包"
        openPanel.allowedContentTypes = [.zip]
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false

        NSApp.activate(ignoringOtherApps: true)
        guard openPanel.runModal() == .OK, let zipURL = openPanel.url else { return }

        let baseName = zipURL.deletingPathExtension().lastPathComponent
        let safeSlug = baseName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        let targetDir = Self.modelsRootDirectory.appendingPathComponent("imported_\(safeSlug)_\(Int(Date().timeIntervalSince1970))", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            proc.arguments = ["-qo", zipURL.path, "-d", targetDir.path]
            try proc.run()
            proc.waitUntilExit()

            guard proc.terminationStatus == 0,
                  findModelSettingsRelativePath(in: targetDir) != nil else {
                try? FileManager.default.removeItem(at: targetDir)
                statusMessage = "导入失败：压缩包内未找到有效的 .model3.json。"
                return
            }

            settingsStore.settings.companionModelDirectory = targetDir.path
            settingsStore.settings.companionEnabled = true
            reloadModelFromSettings()
            syncWithSettings()
        } catch {
            statusMessage = "导入模型失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Real-Time Reactions

    func setStreaming(_ streaming: Bool) {
        if streaming {
            lastLocalActivityTime = CACurrentMediaTime()
            recentReplyBuffer = ""
            explicitMoodSeenInTurn = false
            lastInferredMood = nil
            speechVisemeParser.reset()
        }
        guard isLoaded, let webView = panel?.webView else { return }
        webView.evaluateJavaScript("window.vesperPet?.setStreaming(\(streaming ? "true" : "false"));", completionHandler: nil)
    }

    func handleAssistantDelta(_ delta: String) {
        lastLocalActivityTime = CACurrentMediaTime()
        guard isLoaded, let webView = panel?.webView else { return }

        let visemes = speechVisemeParser.push(delta)
        if !visemes.isEmpty {
            webView.evaluateJavaScript("window.vesperPet?.enqueueSpeechVisemes('\(visemes)');", completionHandler: nil)
        }

        // Accumulate rolling text so 1-2 char SSE chunks reliably trigger semantic moods
        // across both Fast Gateway and Antigravity streams.
        recentReplyBuffer.append(delta)
        if recentReplyBuffer.count > 220 {
            recentReplyBuffer = String(recentReplyBuffer.suffix(180))
        }
        if !explicitMoodSeenInTurn,
           let mood = CompanionAnchorLayout.inferMood(from: recentReplyBuffer),
           mood != lastInferredMood {
            lastInferredMood = mood
            triggerMood(mood, durationMs: 5600, isExplicit: false)
        }
    }

    func triggerMood(_ mood: CompanionMood, durationMs: Int = 5200, isExplicit: Bool = true) {
        if isExplicit && mood != .gentle && mood != .curious {
            explicitMoodSeenInTurn = true
        }
        guard isLoaded, let webView = panel?.webView else { return }
        webView.evaluateJavaScript("window.vesperPet?.setMood('\(mood.rawValue)', \(durationMs));", completionHandler: nil)
    }

    func nudge(_ kind: String) {
        guard isLoaded, let webView = panel?.webView else { return }
        let escaped = kind.replacingOccurrences(of: "'", with: "\\'")
        webView.evaluateJavaScript("window.vesperPet?.nudge('\(escaped)');", completionHandler: nil)
    }

    func applyAffectiveBaseline(_ baseline: AffectiveLive2DBaseline) {
        pendingAffectiveBaseline = baseline
        guard isLoaded, let webView = panel?.webView else { return }
        webView.evaluateJavaScript(
            String(format: "window.vesperPet?.setAffective(%.3f, %.3f);", baseline.baseMouthForm, baseline.eyeLiveliness),
            completionHandler: nil
        )
    }

    func setAudioLipSync(openY: Double, formDelta: Double) {
        guard isLoaded, let webView = panel?.webView else { return }
        webView.evaluateJavaScript(
            String(format: "window.vesperPet?.setAudioLipSync(%.3f, %.3f);", openY, formDelta),
            completionHandler: nil
        )
    }

    // MARK: - Panel Setup

    private func ensurePanel() -> CompanionPetPanel {
        if let panel { return panel }

        let modelDirBox = ModelDirBox(initial: activeModelDirectoryURL)
        self.modelDirBox = modelDirBox

        let handler = CompanionSchemeHandler(
            runtimeDirectory: Self.runtimeDirectory,
            accessoriesDirectory: Self.accessoriesDirectory,
            outfitsDirectory: Self.outfitsDirectory
        ) {
            modelDirBox.current
        }
        self.schemeHandler = handler

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: CompanionSchemeHandler.scheme)
        config.userContentController.add(WeakScriptMessageHandler(delegate: self), name: "vesperPet")

        let initialRect = bottomLeftCornerRect()
        let newPanel = CompanionPetPanel(contentRect: initialRect, webConfiguration: config)
        newPanel.onTapCompanion = { [weak self] in
            self?.onTapCompanion?()
        }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: newPanel,
            queue: .main
        ) { [weak self, weak newPanel] _ in
            MainActor.assumeIsolated {
                guard let self, let newPanel else { return }
                self.isPanelOccluded = !newPanel.occlusionState.contains(.visible)
                self.syncStagePauseState()
            }
        }
        newPanel.setTapToDismissActive(isWhisperVisible)

        if let stageURL = URL(string: "\(CompanionSchemeHandler.scheme)://app/stage.html") {
            newPanel.webView.load(URLRequest(url: stageURL))
        }

        self.panel = newPanel
        return newPanel
    }

    func triggerModelLoad(relativePath: String) {
        modelDirBox?.current = activeModelDirectoryURL
        guard let webView = panel?.webView else { return }
        let encoded = relativePath
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        let modelURL = "\(CompanionSchemeHandler.scheme)://model/\(encoded)"
        webView.evaluateJavaScript("window.vesperPet?.loadModel('\(modelURL)');", completionHandler: nil)
    }

    private func findModelSettingsRelativePath(in directory: URL) -> String? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let baseStd = directory.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent.lowercased()
            if name.hasSuffix(".model3.json") && name != "items_pinned_to_model.json" {
                let fullPath = fileURL.standardizedFileURL.path
                if fullPath.hasPrefix(baseStd + "/") {
                    return String(fullPath.dropFirst(baseStd.count + 1))
                }
            }
        }
        return nil
    }
}
