import Foundation

/// Output snapshot produced by `MusicBeatDetector` to drive a silky 60fps phase-locked
/// Live2D musical groove oscillator without per-frame jitter or twitching.
public struct MusicRhythmFrame: Sendable, Equatable {
    /// Smoothed overall musical loudness / groove energy in [0, 1].
    public let energy: Double
    /// Monotonically increasing counter incremented ONLY on confirmed strong downbeats.
    public let beatSerial: Int
    /// True once sustained music audio is detected; fades smoothly back to false after silence.
    public let isActive: Bool
    /// Smoothed musical tempo in [72, 132] BPM (fast tracks automatically halve to a graceful half-time groove).
    public let estimatedBPM: Double

    public static let idle = MusicRhythmFrame(
        energy: 0,
        beatSerial: 0,
        isActive: false,
        estimatedBPM: 96
    )

    public init(
        energy: Double,
        beatSerial: Int = 0,
        isActive: Bool,
        estimatedBPM: Double = 96
    ) {
        self.energy = energy
        self.beatSerial = beatSerial
        self.isActive = isActive
        self.estimatedBPM = estimatedBPM
    }
}

/// Calm, musically grounded low-frequency beat & tempo tracker for Live2D companion grooving.
/// Instead of emitting twitchy raw audio spikes, it extracts a heavily smoothed loudness envelope,
/// a half-time-aware BPM estimate in [72, 132], and clean debounced downbeat sync pings (`beatSerial`).
public struct MusicBeatDetector: Sendable {
    private var prevBassRMS: Double = 0
    private var fluxHistory: [Double] = []
    private var bassHistory: [Double] = []
    private var beatIntervals: [Double] = []

    private var smoothedEnergy: Double = 0
    private var smoothedBPM: Double = 96.0
    private var beatSerial: Int = 0
    private var elapsedTime: Double = 0
    private var lastBeatTime: Double = -10.0
    private var activeAccumulatedSeconds: Double = 0
    private var silentAccumulatedSeconds: Double = 0
    private var isActive: Bool = false

    private let maxHistoryCount = 60
    private let noiseFloorRMS = 0.0045
    private let minBeatInterval = 0.40 // Prevent twitchy sub-beat triggers; max 150 BPM raw onset

    public init() {}

    public mutating func reset() {
        prevBassRMS = 0
        fluxHistory.removeAll(keepingCapacity: true)
        bassHistory.removeAll(keepingCapacity: true)
        beatIntervals.removeAll(keepingCapacity: true)
        smoothedEnergy = 0
        smoothedBPM = 96.0
        beatSerial = 0
        elapsedTime = 0
        lastBeatTime = -10.0
        activeAccumulatedSeconds = 0
        silentAccumulatedSeconds = 0
        isActive = false
    }

    public mutating func process(bassRMS: Double, fullRMS: Double, dt: Double) -> MusicRhythmFrame {
        let clampedDT = min(max(dt, 0.005), 0.15)
        elapsedTime += clampedDT

        let safeBass = max(0, bassRMS)
        let safeFull = max(0, fullRMS)

        // Require ~0.45s of sustained playback before grooving so short notification sounds never trigger movement.
        let signalLevel = max(safeBass * 1.15, safeFull)
        if signalLevel >= noiseFloorRMS {
            activeAccumulatedSeconds += clampedDT
            silentAccumulatedSeconds = 0
            if !isActive && activeAccumulatedSeconds >= 0.45 {
                isActive = true
            }
        } else {
            silentAccumulatedSeconds += clampedDT
            activeAccumulatedSeconds = max(0, activeAccumulatedSeconds - clampedDT * 1.4)
            if isActive && silentAccumulatedSeconds >= 1.50 {
                isActive = false
                beatIntervals.removeAll(keepingCapacity: true)
            }
        }

        // Low-band positive energy flux isolates kick/bass downbeats cleanly from vocals and hi-hats.
        let flux = max(0, safeBass - prevBassRMS)
        prevBassRMS = safeBass

        fluxHistory.append(flux)
        if fluxHistory.count > maxHistoryCount {
            fluxHistory.removeFirst()
        }
        bassHistory.append(safeBass)
        if bassHistory.count > maxHistoryCount {
            bassHistory.removeFirst()
        }

        let avgFlux = fluxHistory.reduce(0, +) / Double(max(1, fluxHistory.count))
        let avgBass = bassHistory.reduce(0, +) / Double(max(1, bassHistory.count))
        let adaptiveFluxThreshold = max(0.0055, avgFlux * 1.80)

        let sinceLastBeat = elapsedTime - lastBeatTime
        let confirmedDownbeat = flux > adaptiveFluxThreshold
            && safeBass > max(0.009, avgBass * 1.12)
            && sinceLastBeat >= minBeatInterval

        if isActive && confirmedDownbeat {
            if lastBeatTime > 0 && sinceLastBeat <= 1.35 {
                beatIntervals.append(sinceLastBeat)
                if beatIntervals.count > 10 {
                    beatIntervals.removeFirst()
                }
                if let targetBPM = computeTargetBPM() {
                    // Gently glide BPM estimate so head groove tempo never jumps abruptly.
                    smoothedBPM += (targetBPM - smoothedBPM) * 0.25
                }
            }
            lastBeatTime = elapsedTime
            beatSerial &+= 1
        }

        // Heavily smoothed loudness envelope (VU-meter feel) so amplitude glides effortlessly.
        let normalizedTarget: Double
        if isActive {
            let weighted = safeBass * 0.68 + safeFull * 0.32
            normalizedTarget = min(1.0, max(0.28, weighted * 7.8))
        } else {
            normalizedTarget = 0
        }
        let energyRate = isActive ? 2.4 : 2.0
        smoothedEnergy += (normalizedTarget - smoothedEnergy) * (1.0 - exp(-clampedDT * energyRate))
        if smoothedEnergy < 0.005 {
            smoothedEnergy = 0
        }

        return MusicRhythmFrame(
            energy: smoothedEnergy,
            beatSerial: beatSerial,
            isActive: isActive,
            estimatedBPM: smoothedBPM
        )
    }

    private func computeTargetBPM() -> Double? {
        guard beatIntervals.count >= 3 else { return nil }
        let sorted = beatIntervals.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0.30 else { return nil }
        var bpm = 60.0 / median
        // Keep groove in an unhurried, graceful [72, 132] BPM window (halving frantic tempos cleanly).
        while bpm < 72 { bpm *= 2 }
        while bpm > 132 { bpm /= 2 }
        return bpm
    }
}
