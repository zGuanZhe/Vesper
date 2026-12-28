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
    private static let echoMusicBundleID = "com.hoowhoami.echomusic"

    let settingsStore: SettingsStore
    private(set) var status: MusicRhythmStatus = .disabled
    private(set) var currentFrame: MusicRhythmFrame = .idle
    private(set) var isAuditioning: Bool = false

    var onRhythmFrame: ((MusicRhythmFrame, Double) -> Void)?

    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tappedProcessIDs: Set<AudioObjectID> = []
    private var activeSourceMode: MusicRhythmSource?
    private var dspBridge = ProcessTapDSPBridge()
    private var beatDetector = MusicBeatDetector()

    private var tickTimer: Timer?
    private var reconcileTimer: Timer?
    private var lastTickTime: CFTimeInterval = CACurrentMediaTime()
    private var lastPushTime: CFTimeInterval = 0
    private var lastDiagLogTime: CFTimeInterval = 0
    private var lastPushedBeatSerial: Int = 0
    private var lastSentWasActive: Bool = false
    private var silentWhileAppRunningSeconds: Double = 0
    private var nonZeroFrameEverSeen: Bool = false
    private nonisolated let observerBox = WorkspaceObserverBox()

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
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconcilePeriodically()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer
    }

    private func ensureTickTimer() {
        guard tickTimer == nil else { return }
        lastTickTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleTick()
            }
        }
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

        tappedProcessIDs = Set(targetProcessObjects)
        let label = source == .echoMusic ? "EchoMusic" : "系统音频"
        status = .listeningSilent(label)
        ensureTickTimer()
        Self.logger.info("Started music rhythm tap for \(label, privacy: .public) (processes=\(targetProcessObjects.count), sr=\(Int(sampleRate)))")
    }

    private func teardownTap() {
        let aggID = aggregateDeviceID
        if let procID = ioProcID, aggID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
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
        } else if stats.sampleCount > 0 {
            silentWhileAppRunningSeconds += dt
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

    // MARK: - Core Audio Process Discovery Helpers

    private static func findEchoMusicAudioProcesses() -> [AudioObjectID] {
        let allObjects = listAllAudioProcessObjects()
        var matches: [AudioObjectID] = []

        for objID in allObjects {
            if let bid = queryProcessBundleID(objID)?.lowercased(),
               bid.contains("echomusic") || bid == echoMusicBundleID {
                matches.append(objID)
                continue
            }
            if let pid = queryProcessPID(objID),
               let execPath = executablePath(for: pid)?.lowercased(),
               execPath.contains("/echomusic.app/") {
                matches.append(objID)
            }
        }
        return matches
    }

    private static func isAnyTargetRunningOutput(_ targets: Set<AudioObjectID>, source: MusicRhythmSource) -> Bool {
        if source == .systemAudio { return true }
        for objID in targets {
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    private static func listAllAudioProcessObjects() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objects) == noErr else {
            return []
        }
        return objects
    }

    private static func translatePIDToAudioProcessObject(_ pid: pid_t) -> AudioObjectID? {
        var mutablePID = pid
        var objID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            UInt32(MemoryLayout<pid_t>.size),
            &mutablePID,
            &size,
            &objID
        )
        guard status == noErr, objID != AudioObjectID(kAudioObjectUnknown) else { return nil }
        return objID
    }

    private static func queryProcessPID(_ objID: AudioObjectID) -> pid_t? {
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &pid) == noErr else { return nil }
        return pid
    }

    private static func queryProcessBundleID(_ objID: AudioObjectID) -> String? {
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(objID, &addr, 0, nil, &size, &cfStr) == noErr,
              let value = cfStr?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }

    private static func queryNominalSampleRate(deviceID: AudioObjectID) -> Double? {
        var rate: Float64 = 48_000.0
        var size = UInt32(MemoryLayout<Float64>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate) == noErr, rate > 8_000 else {
            return nil
        }
        return rate
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buf = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(decoding: buf.prefix(Int(len)), as: UTF8.self)
    }
}

private final class WorkspaceObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var observers: [NSObjectProtocol] = []

    func set(_ list: [NSObjectProtocol]) {
        lock.lock()
        observers = list
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        let current = observers
        observers.removeAll()
        lock.unlock()
        for obs in current {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }
}

// MARK: - Lock-Protected Nonisolated 3-Band Crossover Energy Bridge

private struct DSPStatsSnapshot: Sendable {
    let bassRMS: Double
    let midRMS: Double
    let highRMS: Double
    let fullRMS: Double
    let sampleCount: Int
}

/// Computes a zero-allocation 3-band crossover (bass < 175Hz, mid 175-2200Hz, high > 2200Hz)
/// plus full-band RMS on Core Audio's delivery queue via two 2-pole Butterworth low-pass biquads.
private final class ProcessTapDSPBridge: @unchecked Sendable {
    private var lock = os_unfair_lock_s()
    // Low-pass #1 (175 Hz -> kick/sub-bass)
    private var b0Low: Double = 0.000130
    private var b1Low: Double = 0.000260
    private var b2Low: Double = 0.000130
    private var a1Low: Double = -1.9675
    private var a2Low: Double = 0.9680
    private var lx1: Double = 0
    private var lx2: Double = 0
    private var ly1: Double = 0
    private var ly2: Double = 0

    // Low-pass #2 (2200 Hz -> mid = lp2 - lp1, high = x - lp2)
    private var b0Mid: Double = 0.0176
    private var b1Mid: Double = 0.0352
    private var b2Mid: Double = 0.0176
    private var a1Mid: Double = -1.589
    private var a2Mid: Double = 0.659
    private var mx1: Double = 0
    private var mx2: Double = 0
    private var my1: Double = 0
    private var my2: Double = 0

    private var sumBassSq: Double = 0
    private var sumMidSq: Double = 0
    private var sumHighSq: Double = 0
    private var sumFullSq: Double = 0
    private var sampleCount: Int = 0

    func configure(sampleRate: Double) {
        let fs = max(8_000, sampleRate)
        let lowC = Self.butterworthLowPass(fc: 175.0, fs: fs)
        let midC = Self.butterworthLowPass(fc: min(2_200.0, fs * 0.35), fs: fs)

        os_unfair_lock_lock(&lock)
        b0Low = lowC.b0; b1Low = lowC.b1; b2Low = lowC.b2; a1Low = lowC.a1; a2Low = lowC.a2
        b0Mid = midC.b0; b1Mid = midC.b1; b2Mid = midC.b2; a1Mid = midC.a1; a2Mid = midC.a2
        lx1 = 0; lx2 = 0; ly1 = 0; ly2 = 0
        mx1 = 0; mx2 = 0; my1 = 0; my2 = 0
        os_unfair_lock_unlock(&lock)
    }

    private static func butterworthLowPass(fc: Double, fs: Double) -> (b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        let k = tan(.pi * fc / fs)
        let norm = 1.0 / (1.0 + sqrt(2.0) * k + k * k)
        let b0 = k * k * norm
        let b1 = 2.0 * b0
        let b2 = b0
        let a1 = 2.0 * (k * k - 1.0) * norm
        let a2 = (1.0 - sqrt(2.0) * k + k * k) * norm
        return (b0, b1, b2, a1, a2)
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        lx1 = 0; lx2 = 0; ly1 = 0; ly2 = 0
        mx1 = 0; mx2 = 0; my1 = 0; my2 = 0
        sumBassSq = 0; sumMidSq = 0; sumHighSq = 0; sumFullSq = 0; sampleCount = 0
        os_unfair_lock_unlock(&lock)
    }

    func consume(bufferList: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        guard !abl.isEmpty else { return }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        let firstBuf = abl[0]
        guard let rawPtr = firstBuf.mData, firstBuf.mDataByteSize >= 4 else { return }
        let channels = max(1, Int(firstBuf.mNumberChannels))
        let floatCount = Int(firstBuf.mDataByteSize) / MemoryLayout<Float>.size
        let ptr = rawPtr.assumingMemoryBound(to: Float.self)

        if abl.count == 1 && channels >= 2 {
            let frames = floatCount / channels
            for f in 0..<frames {
                let base = f * channels
                let mono = 0.5 * (Double(ptr[base]) + Double(ptr[base + 1]))
                accumulateSampleLocked(mono)
            }
        } else if abl.count >= 2,
                  let rightRaw = abl[1].mData {
            let rightPtr = rightRaw.assumingMemoryBound(to: Float.self)
            let frames = min(floatCount, Int(abl[1].mDataByteSize) / MemoryLayout<Float>.size)
            for f in 0..<frames {
                let mono = 0.5 * (Double(ptr[f]) + Double(rightPtr[f]))
                accumulateSampleLocked(mono)
            }
        } else {
            for f in 0..<floatCount {
                accumulateSampleLocked(Double(ptr[f]))
            }
        }
    }

    private func accumulateSampleLocked(_ x: Double) {
        guard x.isFinite else { return }
        let bass = b0Low * x + b1Low * lx1 + b2Low * lx2 - a1Low * ly1 - a2Low * ly2
        lx2 = lx1; lx1 = x
        ly2 = ly1; ly1 = bass

        let lowMid = b0Mid * x + b1Mid * mx1 + b2Mid * mx2 - a1Mid * my1 - a2Mid * my2
        mx2 = mx1; mx1 = x
        my2 = my1; my1 = lowMid

        let mid = lowMid - bass
        let high = x - lowMid

        sumFullSq += x * x
        sumBassSq += bass * bass
        sumMidSq += mid * mid
        sumHighSq += high * high
        sampleCount += 1
    }

    func drain() -> DSPStatsSnapshot {
        os_unfair_lock_lock(&lock)
        let n = sampleCount
        let bass = sumBassSq
        let mid = sumMidSq
        let high = sumHighSq
        let full = sumFullSq
        sumBassSq = 0
        sumMidSq = 0
        sumHighSq = 0
        sumFullSq = 0
        sampleCount = 0
        os_unfair_lock_unlock(&lock)

        guard n > 0 else {
            return DSPStatsSnapshot(bassRMS: 0, midRMS: 0, highRMS: 0, fullRMS: 0, sampleCount: 0)
        }
        let invN = 1.0 / Double(n)
        return DSPStatsSnapshot(
            bassRMS: sqrt(bass * invN),
            midRMS: sqrt(mid * invN),
            highRMS: sqrt(high * invN),
            fullRMS: sqrt(full * invN),
            sampleCount: n
        )
    }
}
