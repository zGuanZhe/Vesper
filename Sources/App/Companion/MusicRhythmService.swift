import AppKit
import CoreAudio
import Darwin
import Foundation
import Observation
import OSLog
import VesperCore

enum MusicRhythmStatus: Equatable {
    case disabled
    case waitingForApp(String)
    case listeningSilent(String)
    case grooving(sourceName: String, bpm: Int, style: MusicRhythmStyle)
    case permissionHint(String)
    case error(String)

    var summaryText: String {
        switch self {
        case .disabled:
            return "已关闭"
        case .waitingForApp(let app):
            return "等待 \(app) 播放音乐…"
        case .listeningSilent(let src):
            return "正在监听 \(src)（当前静音或暂停）"
        case .grooving(let src, let bpm, let style):
            return bpm > 0
                ? "正随 \(src) 律动（\(style.displayName) · 约 \(bpm) BPM）♪"
                : "正随 \(src) 轻轻律动 ♪"
        case .permissionHint(let src):
            return "已连上 \(src) 但收到静音帧，请检查「系统音频录制」权限"
        case .error(let msg):
            return "音频采集异常：\(msg)"
        }
    }

    var isGrooving: Bool {
        if case .grooving = self { return true }
        return false
    }
}

/// Captures playback audio natively on macOS 14.2+/26+ via `AudioHardwareCreateProcessTap`
/// (defaulting to EchoMusic & its Electron audio helpers, or system audio excluding Vesper)
/// and feeds real-time low-band beat/groove signals into `CompanionPetController`.
@Observable
@MainActor
final class MusicRhythmService {
    private static let logger = Logger(subsystem: "com.guan.Vesper", category: "musicRhythm")
    static let echoMusicBundleID = "com.hoowhoami.echomusic"

    let settingsStore: SettingsStore
    private(set) var status: MusicRhythmStatus = .disabled
    private(set) var isAuditioning: Bool = false

    @ObservationIgnored private(set) var currentFrame: MusicRhythmFrame = .idle
    @ObservationIgnored var onRhythmFrame: ((MusicRhythmFrame, Double) -> Void)?

    @ObservationIgnored private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var ioProcID: AudioDeviceIOProcID?
    @ObservationIgnored private var isAudioDeviceRunning: Bool = false
    @ObservationIgnored private var tappedProcessIDs: Set<AudioObjectID> = []
    @ObservationIgnored private var activeSourceMode: MusicRhythmSource?
    @ObservationIgnored private var dspBridge = ProcessTapDSPBridge()
    @ObservationIgnored private var beatDetector = MusicBeatDetector()

    @ObservationIgnored private var tickTimer: Timer?
    @ObservationIgnored private var reconcileTimer: Timer?
    @ObservationIgnored private var isTickAtIdleCadence: Bool = false
    @ObservationIgnored private var lastTickTime: CFTimeInterval = CACurrentMediaTime()
    @ObservationIgnored private var lastPushTime: CFTimeInterval = 0
    @ObservationIgnored private var lastDiagLogTime: CFTimeInterval = 0
    @ObservationIgnored private var lastPushedBeatSerial: Int = 0
    @ObservationIgnored private var lastSentWasActive: Bool = false
    @ObservationIgnored private var silentWhileAppRunningSeconds: Double = 0
    @ObservationIgnored private var nonZeroFrameEverSeen: Bool = false
    @ObservationIgnored private nonisolated let observerBox = WorkspaceObserverBox()

    init(settingsStore: SettingsStore = .shared) {
        self.settingsStore = settingsStore
        installWorkspaceObservers()
    }

    deinit {
        observerBox.removeAll()
    }

    func syncWithSettings() {
        let s = settingsStore.settings
        guard s.companionEnabled && s.musicRhythmEnabled else {
            stop()
            status = .disabled
            return
        }
        startOrReconcile(forceRebuild: activeSourceMode != s.musicRhythmSource)
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        reconcileTimer?.invalidate()
        reconcileTimer = nil
        teardownTap()
        beatDetector.reset()
        currentFrame = .idle
        if lastSentWasActive {
            lastSentWasActive = false
            onRhythmFrame?(.idle, settingsStore.settings.musicRhythmIntensity)
        }
        activeSourceMode = nil
    }

    func toggleAuditionGroove() {
        isAuditioning.toggle()
        if isAuditioning {
            let demo = MusicRhythmFrame(
                energy: 0.72,
                beatSerial: 1,
                beatStrength: 0.65,
                isActive: true,
                estimatedBPM: 104,
                punchiness: 0.55
            )
            currentFrame = demo
            status = .grooving(sourceName: "试演", bpm: 104, style: demo.style)
            onRhythmFrame?(demo, settingsStore.settings.musicRhythmIntensity)
        } else {
            currentFrame = .idle
            onRhythmFrame?(.idle, settingsStore.settings.musicRhythmIntensity)
            syncWithSettings()
        }
    }

    func openSystemAudioPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Workspace Lifecycle & Reconciliation

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncWithSettings()
            }
        }
        let termObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncWithSettings()
            }
        }
        observerBox.set([launchObs, termObs])
    }

    private func ensureReconcileTimer() {
        guard reconcileTimer == nil else { return }
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconcilePeriodically()
            }
        }
        timer.tolerance = 0.6
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer
    }

    private func ensureTickTimer(idleCadence: Bool = false) {
        if tickTimer != nil && isTickAtIdleCadence == idleCadence { return }
        tickTimer?.invalidate()
        isTickAtIdleCadence = idleCadence
        lastTickTime = CACurrentMediaTime()
        let interval: TimeInterval = idleCadence ? 0.20 : (1.0 / 20.0)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleTick()
            }
        }
        timer.tolerance = idleCadence ? 0.04 : 0.008
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func reconcilePeriodically() {
        let s = settingsStore.settings
        guard s.companionEnabled && s.musicRhythmEnabled else {
            stop()
            status = .disabled
            return
        }
        startOrReconcile(forceRebuild: false)
    }

    private func startOrReconcile(forceRebuild: Bool) {
        let source = settingsStore.settings.musicRhythmSource
        ensureReconcileTimer()

        switch source {
        case .echoMusic:
            let targets = Self.findEchoMusicAudioProcesses()
            guard !targets.isEmpty else {
                if tapID != AudioObjectID(kAudioObjectUnknown) {
                    teardownTap()
                }
                tickTimer?.invalidate()
                tickTimer = nil
                beatDetector.reset()
                if lastSentWasActive {
                    lastSentWasActive = false
                    onRhythmFrame?(.idle, settingsStore.settings.musicRhythmIntensity)
                }
                currentFrame = .idle
                activeSourceMode = source
                status = .waitingForApp("EchoMusic")
                return
            }

            let targetSet = Set(targets)
            if !forceRebuild && activeSourceMode == .echoMusic && targetSet == tappedProcessIDs && tapID != AudioObjectID(kAudioObjectUnknown) {
                // Resume halted Core Audio IOProc immediately if EchoMusic started outputting audio again.
                if !isAudioDeviceRunning && Self.isAnyTargetRunningOutput(targetSet, source: .echoMusic) {
                    resumeAudioDeviceIfNeeded()
                }
                return
            }
            if !Self.isAnyTargetRunningOutput(targetSet, source: .echoMusic) {
                // EchoMusic is open but paused/silent -> keep 0% Core Audio HAL load until playback begins.
                if tapID != AudioObjectID(kAudioObjectUnknown) {
                    suspendAudioDeviceForSilence()
                }
                tappedProcessIDs = targetSet
                activeSourceMode = source
                status = .listeningSilent("EchoMusic")
                return
            }
            setupTap(for: .echoMusic, targetProcessObjects: targets)

        case .systemAudio:
            if !forceRebuild && activeSourceMode == .systemAudio && tapID != AudioObjectID(kAudioObjectUnknown) {
                return
            }
            let ownObj = Self.translatePIDToAudioProcessObject(ProcessInfo.processInfo.processIdentifier)
            let excluded = ownObj.map { [$0] } ?? []
            setupTap(for: .systemAudio, excludedProcessObjects: excluded)
        }
    }

    // MARK: - Core Audio Process Tap

    private func setupTap(
        for source: MusicRhythmSource,
        targetProcessObjects: [AudioObjectID] = [],
        excludedProcessObjects: [AudioObjectID] = []
    ) {
        teardownTap()
        dspBridge.reset()
        beatDetector.reset()
        silentWhileAppRunningSeconds = 0
        nonZeroFrameEverSeen = false
        activeSourceMode = source

        let tapDescription: CATapDescription
        switch source {
        case .echoMusic:
            tapDescription = CATapDescription(stereoMixdownOfProcesses: targetProcessObjects)
        case .systemAudio:
            tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcessObjects)
        }
        tapDescription.uuid = UUID()
        tapDescription.name = "Vesper Music Rhythm Tap"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &newTapID)
        guard tapStatus == noErr, newTapID != AudioObjectID(kAudioObjectUnknown) else {
            Self.logger.error("AudioHardwareCreateProcessTap failed: \(tapStatus)")
            status = .error("OSStatus \(tapStatus)")
            return
        }
        tapID = newTapID

        let aggUID = "com.guan.vesper.rhythm.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "VesperMusicRhythmAggregate",
            kAudioAggregateDeviceUIDKey as String: aggUID,
            kAudioAggregateDeviceTapListKey as String: [
                [
                    kAudioSubTapUIDKey as String: tapDescription.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey as String: true
                ]
            ],
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceIsStackedKey as String: false
        ]

        var newAggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAggID)
        guard aggStatus == noErr, newAggID != AudioObjectID(kAudioObjectUnknown) else {
            Self.logger.error("AudioHardwareCreateAggregateDevice failed: \(aggStatus)")
            AudioHardwareDestroyProcessTap(newTapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
            status = .error("聚合设备创建失败 (\(aggStatus))")
            return
        }
        aggregateDeviceID = newAggID

        // Query stream sample rate to configure the 160Hz bass low-pass filter accurately.
        let sampleRate = Self.queryNominalSampleRate(deviceID: newAggID) ?? 48_000.0
        dspBridge.configure(sampleRate: sampleRate)

        let bridge = dspBridge
        let installStatus = Self.installNonisolatedIOProc(
            deviceID: newAggID,
            bridge: bridge,
            outProcID: &ioProcID
        )
        guard installStatus == noErr, let procID = ioProcID else {
            Self.logger.error("AudioDeviceCreateIOProcIDWithBlock failed: \(installStatus)")
            teardownTap()
            status = .error("IOProc 注册失败 (\(installStatus))")
            return
        }

        let startStatus = AudioDeviceStart(newAggID, procID)
        guard startStatus == noErr else {
            Self.logger.error("AudioDeviceStart failed: \(startStatus)")
            teardownTap()
            status = .error("音频流启动失败 (\(startStatus))")
            return
        }
        isAudioDeviceRunning = true

        tappedProcessIDs = Set(targetProcessObjects)
        let label = source == .echoMusic ? "EchoMusic" : "系统音频"
        status = .listeningSilent(label)
        ensureTickTimer()
        Self.logger.info("Started music rhythm tap for \(label, privacy: .public) (processes=\(targetProcessObjects.count), sr=\(Int(sampleRate)))")
    }

    private func suspendAudioDeviceForSilence() {
        if isAudioDeviceRunning,
           let procID = ioProcID,
           aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggregateDeviceID, procID)
            isAudioDeviceRunning = false
        }
        tickTimer?.invalidate()
        tickTimer = nil
        dspBridge.reset()
        beatDetector.reset()
        if lastSentWasActive {
            lastSentWasActive = false
            onRhythmFrame?(.idle, settingsStore.settings.musicRhythmIntensity)
        }
        currentFrame = .idle
    }

    private func resumeAudioDeviceIfNeeded() {
        guard !isAudioDeviceRunning,
              let procID = ioProcID,
              aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        dspBridge.reset()
        beatDetector.reset()
        silentWhileAppRunningSeconds = 0
        if AudioDeviceStart(aggregateDeviceID, procID) == noErr {
            isAudioDeviceRunning = true
            ensureTickTimer(idleCadence: false)
        }
    }

    private func teardownTap() {
        let aggID = aggregateDeviceID
        if let procID = ioProcID, aggID != AudioObjectID(kAudioObjectUnknown) {
            if isAudioDeviceRunning {
                AudioDeviceStop(aggID, procID)
            }
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
        isAudioDeviceRunning = false
        ioProcID = nil
        if aggID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = AudioObjectID(kAudioObjectUnknown)
        tappedProcessIDs.removeAll()
    }

    /// Created inside a `nonisolated static` function so Swift 6 never injects `@MainActor`
    /// isolation checks into Core Audio's audio-delivery thread.
    private nonisolated static func installNonisolatedIOProc(
        deviceID: AudioObjectID,
        bridge: ProcessTapDSPBridge,
        outProcID: inout AudioDeviceIOProcID?
    ) -> OSStatus {
        let audioQueue = DispatchQueue(label: "com.guan.vesper.music-rhythm-dsp", qos: .userInitiated)
        return AudioDeviceCreateIOProcIDWithBlock(&outProcID, deviceID, audioQueue) { _, inInputData, _, _, _ in
            bridge.consume(bufferList: inInputData)
        }
    }

    // MARK: - 30Hz Beat Frame Processing

    private func handleTick() {
        guard !isAuditioning else { return }
        let now = CACurrentMediaTime()
        let dt = min(max(now - lastTickTime, 0.008), 0.12)
        lastTickTime = now

        let stats = dspBridge.drain()
        let frame = beatDetector.process(
            bassRMS: stats.bassRMS,
            midRMS: stats.midRMS,
            highRMS: stats.highRMS,
            fullRMS: stats.fullRMS,
            dt: dt
        )
        currentFrame = frame

        let sourceLabel = (activeSourceMode ?? settingsStore.settings.musicRhythmSource) == .echoMusic
            ? "EchoMusic"
            : "系统音频"

        if stats.fullRMS > 0.0005 {
            nonZeroFrameEverSeen = true
            silentWhileAppRunningSeconds = 0
            if isTickAtIdleCadence {
                ensureTickTimer(idleCadence: false)
            }
        } else if stats.sampleCount > 0 {
            silentWhileAppRunningSeconds += dt
            if !isTickAtIdleCadence && silentWhileAppRunningSeconds >= 5.0 {
                ensureTickTimer(idleCadence: true)
            }
            if activeSourceMode == .echoMusic && silentWhileAppRunningSeconds >= 8.0 && !Self.isAnyTargetRunningOutput(tappedProcessIDs, source: .echoMusic) {
                suspendAudioDeviceForSilence()
                status = .listeningSilent(sourceLabel)
                return
            }
        }

        if frame.isActive {
            status = .grooving(sourceName: sourceLabel, bpm: Int(round(frame.estimatedBPM)), style: frame.style)
            if now - lastDiagLogTime >= 2.5 {
                lastDiagLogTime = now
                Self.logger.notice("rhythm bpm=\(String(format: "%.1f", frame.estimatedBPM), privacy: .public) style=\(frame.style.rawValue, privacy: .public) norm=\(String(format: "%.2f", frame.tempoNorm), privacy: .public) punch=\(String(format: "%.2f", frame.punchiness), privacy: .public) E=\(String(format: "%.2f", frame.energy), privacy: .public) bass=\(String(format: "%.3f", stats.bassRMS), privacy: .public) mid=\(String(format: "%.3f", stats.midRMS), privacy: .public) high=\(String(format: "%.3f", stats.highRMS), privacy: .public) beats=\(frame.beatSerial)")
            }
            let beatChanged = frame.beatSerial != lastPushedBeatSerial
            // Push at ~10Hz (or immediately on a confirmed downbeat) so WKWebView runs smoothly at 60fps
            // without 30Hz JS-bridge contention against cursor gaze updates.
            if !lastSentWasActive || beatChanged || (now - lastPushTime) >= 0.10 {
                lastSentWasActive = true
                lastPushTime = now
                lastPushedBeatSerial = frame.beatSerial
                onRhythmFrame?(frame, settingsStore.settings.musicRhythmIntensity)
            }
        } else {
            if lastSentWasActive {
                lastSentWasActive = false
                lastPushTime = now
                onRhythmFrame?(.idle, settingsStore.settings.musicRhythmIntensity)
            }
            if !nonZeroFrameEverSeen && silentWhileAppRunningSeconds >= 4.0 && Self.isAnyTargetRunningOutput(tappedProcessIDs, source: activeSourceMode ?? .echoMusic) {
                status = .permissionHint(sourceLabel)
            } else {
                status = .listeningSilent(sourceLabel)
            }
        }
    }
}
