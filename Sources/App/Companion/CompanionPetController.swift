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

    private(set) var isLoaded: Bool = false
    private(set) var availableExpressions: [String] = []
    private(set) var statusMessage: String = "准备加载桌面伴侣…"

    var onCompanionMoved: ((NSRect) -> Void)?
    var onTapCompanion: (() -> Void)?

    private var panel: CompanionPetPanel?
    private var schemeHandler: CompanionSchemeHandler?
    private var modelDirBox: ModelDirBox?
    private var isStageBooted = false
    private var activeModelRelativeSettingsPath: String?
    private var mousePollTimer: Timer?
    private var lastSentGaze: CGPoint = .zero
    private var lastMouseLocation: NSPoint = .zero
    private var lastLocalActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var hasSentGaze: Bool = false
    private var lastIdlePushTime: CFTimeInterval = 0
    private var recentReplyBuffer: String = ""
    private var explicitMoodSeenInTurn: Bool = false
    private var lastInferredMood: CompanionMood?
    private var speechVisemeParser = CompanionSpeechVisemeParser()
    private var pendingAffectiveBaseline: AffectiveLive2DBaseline?
    private var activeModelDirectoryURL: URL
    private var isChatOpen: Bool = false
    private var isWhisperVisible: Bool = false
    private var isFadedForMouse: Bool = false
    private nonisolated(unsafe) var screenObserver: NSObjectProtocol?
    private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?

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
                self?.nudge("wake")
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
        startMouseTracking()
        updateProximityFade(for: NSEvent.mouseLocation)

        if isStageBooted && !isLoaded {
            triggerModelLoad(relativePath: modelRelPath)
        }
    }

    func hide() {
        stopMouseTracking()
        panel?.orderOut(nil)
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

    func setMusicRhythm(_ frame: MusicRhythmFrame, intensity: Double) {
        guard isLoaded, let webView = panel?.webView else { return }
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

    func triggerExpression(_ name: String, durationMs: Int = 0) {
        guard isLoaded, let webView = panel?.webView else { return }
        let escaped = name.replacingOccurrences(of: "'", with: "\\'")
        webView.evaluateJavaScript("window.vesperPet?.setExpression('\(escaped)', \(durationMs));", completionHandler: nil)
    }

    func clearExpression() {
        guard isLoaded, let webView = panel?.webView else { return }
        webView.evaluateJavaScript("window.vesperPet?.clearExpression();", completionHandler: nil)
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
        newPanel.setTapToDismissActive(isWhisperVisible)

        if let stageURL = URL(string: "\(CompanionSchemeHandler.scheme)://app/stage.html") {
            newPanel.webView.load(URLRequest(url: stageURL))
        }

        self.panel = newPanel
        return newPanel
    }

    private func triggerModelLoad(relativePath: String) {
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

    // MARK: - Fixed Bottom-Left Corner & Hover Auto-Hide

    private func bottomLeftCornerRect() -> NSRect {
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

    private func startMouseTracking() {
        guard mousePollTimer == nil else { return }
        // Poll NSEvent.mouseLocation at ~30Hz. Unlike NSEvent global mouseMoved monitors,
        // NSEvent.mouseLocation works reliably across all apps without Accessibility permission.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMouseActivity()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        mousePollTimer = timer
        handleMouseActivity()
    }

    private func stopMouseTracking() {
        mousePollTimer?.invalidate()
        mousePollTimer = nil
        hasSentGaze = false
    }

    private func handleMouseActivity() {
        guard let panel, panel.isVisible else { return }

        let mouse = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        if abs(mouse.x - lastMouseLocation.x) > 1.0 || abs(mouse.y - lastMouseLocation.y) > 1.0 {
            lastMouseLocation = mouse
            lastLocalActivityTime = now
        }
        updateProximityFade(for: mouse)

        guard isLoaded, !isFadedForMouse else { return }

        // Push OS idle duration at ~1Hz so the stage runs restrained tiered idle life (zero permissions).
        // Note: kCGAnyInputEventType is ~0 (UInt32.max), NOT CGEventType.null (0).
        if now - lastIdlePushTime >= 1.0 {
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
           abs(nx - lastSentGaze.x) < 0.002,
           abs(ny - lastSentGaze.y) < 0.002 {
            return
        }
        lastSentGaze = CGPoint(x: nx, y: ny)
        hasSentGaze = true

        panel.webView.evaluateJavaScript(
            String(format: "window.vesperPet?.setGaze(%.3f, %.3f);", nx, ny),
            completionHandler: nil
        )
    }

    private func updateProximityFade(for mouse: NSPoint) {
        guard let panel, panel.isVisible else { return }
        let proximityZone = panel.frame.insetBy(dx: -16, dy: -16)
        let shouldFade = !isChatOpen && !isWhisperVisible && proximityZone.contains(mouse)
        guard shouldFade != isFadedForMouse else { return }
        isFadedForMouse = shouldFade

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
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        let expressions = body["expressions"] as? [String] ?? []
        let errMsg = body["message"] as? String ?? ""

        Task { @MainActor [weak self] in
            guard let self else { return }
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

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: (any WKScriptMessageHandler)?
    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private final class ModelDirBox: @unchecked Sendable {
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
