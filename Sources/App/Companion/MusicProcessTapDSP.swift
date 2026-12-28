import AppKit
import CoreAudio
import Darwin
import Foundation
import VesperCore

extension MusicRhythmService {
    // MARK: - Core Audio Process Discovery Helpers

    static func findEchoMusicAudioProcesses() -> [AudioObjectID] {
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

    static func isAnyTargetRunningOutput(_ targets: Set<AudioObjectID>, source: MusicRhythmSource) -> Bool {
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

    static func listAllAudioProcessObjects() -> [AudioObjectID] {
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

    static func translatePIDToAudioProcessObject(_ pid: pid_t) -> AudioObjectID? {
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

    static func queryProcessPID(_ objID: AudioObjectID) -> pid_t? {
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

    static func queryProcessBundleID(_ objID: AudioObjectID) -> String? {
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

    static func queryNominalSampleRate(deviceID: AudioObjectID) -> Double? {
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

    static func executablePath(for pid: pid_t) -> String? {
        var buf = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(decoding: buf.prefix(Int(len)), as: UTF8.self)
    }
}

final class WorkspaceObserverBox: @unchecked Sendable {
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

struct DSPStatsSnapshot: Sendable {
    let bassRMS: Double
    let midRMS: Double
    let highRMS: Double
    let fullRMS: Double
    let sampleCount: Int
}

/// Computes a zero-allocation 3-band crossover (bass < 175Hz, mid 175-2200Hz, high > 2200Hz)
/// plus full-band RMS on Core Audio's delivery queue via two 2-pole Butterworth low-pass biquads.
final class ProcessTapDSPBridge: @unchecked Sendable {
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
