import Foundation

/// High-level rhythmic character derived from musical tempo and percussive punchiness.
public enum MusicRhythmStyle: String, Sendable, Equatable {
    /// Ballads, acoustic, piano, ambient (~54–84 BPM or gentle non-percussive phrasing).
    case slow
    /// Mid-tempo pop, lo-fi, R&B, chill groove (~84–120 BPM).
    case mid
    /// Upbeat pop, rock, anime, dance/EDM (~120+ BPM with crisp rhythmic drive).
    case upbeat

    public var displayName: String {
        switch self {
        case .slow: return "抒情慢拍"
        case .mid: return "中速摇摆"
        case .upbeat: return "轻快打拍"
        }
    }
}

/// Output snapshot produced by `MusicBeatDetector` to drive a silky 60fps tempo-adaptive
/// Live2D musical performance across slow ballads, mid-tempo grooves, and upbeat tracks.
public struct MusicRhythmFrame: Sendable, Equatable {
    /// Smoothed overall musical loudness / groove energy in [0, 1].
    public let energy: Double
    /// Monotonically increasing counter incremented on confirmed rhythmic beats.
    public let beatSerial: Int
    /// Normalized strength of the latest triggered beat in [0, 1] for organic accent dips.
    public let beatStrength: Double
    /// True once sustained music audio is detected; fades smoothly back to false after silence.
    public let isActive: Bool
    /// Smoothed true musical tempo in [54, 176] BPM (no longer collapsing slow ballads or fast tracks together).
    public let estimatedBPM: Double
    /// Percussive transient sharpness vs. smooth legato phrasing in [0, 1].
    public let punchiness: Double
    /// Continuous tempo/groove intensity in [0, 1] (0 = slow ballad, 0.5 = mid pop, 1 = fast upbeat).
    public let tempoNorm: Double
    /// Discrete rhythm regime derived from `tempoNorm`.
    public let style: MusicRhythmStyle

    public static let idle = MusicRhythmFrame(
        energy: 0,
        beatSerial: 0,
        beatStrength: 0,
        isActive: false,
        estimatedBPM: 88,
        punchiness: 0,
        tempoNorm: 0.35,
        style: .mid
    )

    public init(
        energy: Double,
        beatSerial: Int = 0,
        beatStrength: Double = 0,
        isActive: Bool,
        estimatedBPM: Double = 88,
        punchiness: Double = 0.45,
        tempoNorm: Double? = nil,
        style: MusicRhythmStyle? = nil
    ) {
        let clampedEnergy = min(max(energy, 0), 1)
        let clampedBPM = min(max(estimatedBPM, 54), 176)
        let clampedPunch = min(max(punchiness, 0), 1)
        let computedNorm: Double
        if let tempoNorm {
            computedNorm = min(max(tempoNorm, 0), 1)
        } else {
            computedNorm = Self.computeTempoNorm(bpm: clampedBPM, punchiness: clampedPunch)
        }
        self.energy = clampedEnergy
        self.beatSerial = beatSerial
        self.beatStrength = min(max(beatStrength, 0), 1)
        self.isActive = isActive
        self.estimatedBPM = clampedBPM
        self.punchiness = clampedPunch
        self.tempoNorm = computedNorm
        self.style = style ?? Self.classifyStyle(tempoNorm: computedNorm)
    }

    public static func computeTempoNorm(bpm: Double, punchiness: Double) -> Double {
        // Maps 62 BPM -> ~0.0 (slow ballad), 102 BPM -> ~0.5 (mid pop), 142+ BPM -> 1.0 (upbeat),
        // with a gentle ±0.07 nudge from percussive sharpness so acoustic vs. drum tracks feel distinct.
        let bpmBase = min(max((bpm - 62.0) / 80.0, 0.0), 1.0)
        let punchNudge = (min(max(punchiness, 0.0), 1.0) - 0.50) * 0.14
        return min(max(bpmBase + punchNudge, 0.0), 1.0)
    }

    public static func classifyStyle(tempoNorm: Double) -> MusicRhythmStyle {
        if tempoNorm < 0.34 { return .slow }
        if tempoNorm < 0.68 { return .mid }
        return .upbeat
    }
}

/// Multi-band log-flux & recency-weighted harmonic comb-autocorrelation tempo tracker.
/// Distinguishes slow lyrical ballads (~58–80 BPM), mid-tempo pop/R&B (~85–118 BPM),
/// and fast upbeat rock/anime/EDM (~122–176 BPM) while adapting cleanly across song changes.
public struct MusicBeatDetector: Sendable {
    private var prevLogBass: Double = 0
    private var prevLogMid: Double = 0
    private var prevLogHigh: Double = 0

    private var onsetHistory: [Double] = []
    private var dtHistory: [Double] = []
    private var recentOnsetHistory: [Double] = []
    private var onsetPeakHistory: [Double] = []

    private var smoothedEnergy: Double = 0
    private var smoothedBPM: Double = 88.0
    private var smoothedPunchiness: Double = 0.40
    private var smoothedTempoNorm: Double = 0.35
    private var beatSerial: Int = 0
    private var latestBeatStrength: Double = 0

    private var elapsedTime: Double = 0
    private var lastBeatTime: Double = -10.0
    private var activeAccumulatedSeconds: Double = 0
    private var silentAccumulatedSeconds: Double = 0
    private var isActive: Bool = false

    private var framesSinceTempogram: Int = 0
    private var hasTempoLock: Bool = false
    private var shiftCandidateBPM: Double?
    private var shiftCandidateStreak: Int = 0

    private let maxTempogramFrames = 150 // ~5.0s rolling window at 30Hz (covers 4.5+ beats even at 54 BPM)
    private let maxRecentOnsetFrames = 45
    private let noiseFloorRMS = 0.0045
    private let minBPM = 54.0
    private let maxBPM = 176.0

    public init() {}

    public mutating func reset() {
        prevLogBass = 0
        prevLogMid = 0
        prevLogHigh = 0
        onsetHistory.removeAll(keepingCapacity: true)
        dtHistory.removeAll(keepingCapacity: true)
        recentOnsetHistory.removeAll(keepingCapacity: true)
        onsetPeakHistory.removeAll(keepingCapacity: true)
        smoothedEnergy = 0
        smoothedBPM = 88.0
        smoothedPunchiness = 0.40
        smoothedTempoNorm = 0.35
        beatSerial = 0
        latestBeatStrength = 0
        elapsedTime = 0
        lastBeatTime = -10.0
        activeAccumulatedSeconds = 0
        silentAccumulatedSeconds = 0
        isActive = false
        framesSinceTempogram = 0
        hasTempoLock = false
        shiftCandidateBPM = nil
        shiftCandidateStreak = 0
    }

    /// Backward-compatible 2-band entry point; delegates to the full 3-band analyzer.
    public mutating func process(bassRMS: Double, fullRMS: Double, dt: Double) -> MusicRhythmFrame {
        let approxMid = max(0, fullRMS - bassRMS * 0.55)
        return process(bassRMS: bassRMS, midRMS: approxMid, highRMS: 0, fullRMS: fullRMS, dt: dt)
    }

    /// Processes a 3-band audio RMS frame (typically at 30Hz) and emits a tempo-adaptive rhythm snapshot.
    public mutating func process(
        bassRMS: Double,
        midRMS: Double,
        highRMS: Double,
        fullRMS: Double,
        dt: Double
    ) -> MusicRhythmFrame {
        let clampedDT = min(max(dt, 0.005), 0.15)
        elapsedTime += clampedDT

        let safeBass = max(0, bassRMS)
        let safeMid = max(0, midRMS)
        let safeHigh = max(0, highRMS)
        let safeFull = max(0, fullRMS)

        // Require ~0.45s of sustained playback so short notification chimes never trigger movement.
        let signalLevel = max(safeBass * 1.15, max(safeMid * 1.05, safeFull))
        if signalLevel >= noiseFloorRMS {
            activeAccumulatedSeconds += clampedDT
            silentAccumulatedSeconds = 0
            if !isActive && activeAccumulatedSeconds >= 0.45 {
                isActive = true
                // Start fresh tempogram lock whenever a new song begins after silence.
                hasTempoLock = false
                shiftCandidateBPM = nil
                shiftCandidateStreak = 0
            }
        } else {
            silentAccumulatedSeconds += clampedDT
            activeAccumulatedSeconds = max(0, activeAccumulatedSeconds - clampedDT * 1.4)
            if isActive && silentAccumulatedSeconds >= 1.40 {
                isActive = false
                onsetHistory.removeAll(keepingCapacity: true)
                dtHistory.removeAll(keepingCapacity: true)
                recentOnsetHistory.removeAll(keepingCapacity: true)
                onsetPeakHistory.removeAll(keepingCapacity: true)
                hasTempoLock = false
                shiftCandidateBPM = nil
                shiftCandidateStreak = 0
                latestBeatStrength = 0
            }
        }

        // Log-compressed 3-band positive spectral flux isolates both heavy kick/snare beats
        // and soft piano/guitar chords evenly across quiet ballads and loud EDM masters.
        let logBass = log(1.0 + 42.0 * safeBass)
        let logMid = log(1.0 + 36.0 * safeMid)
        let logHigh = log(1.0 + 28.0 * safeHigh)

        let fluxBass = max(0, logBass - prevLogBass)
        let fluxMid = max(0, logMid - prevLogMid)
        let fluxHigh = max(0, logHigh - prevLogHigh)

        prevLogBass = logBass
        prevLogMid = logMid
        prevLogHigh = logHigh

        let onset = fluxBass * 0.56 + fluxMid * 0.34 + fluxHigh * 0.10

        if isActive {
            onsetHistory.append(onset)
            dtHistory.append(clampedDT)
            if onsetHistory.count > maxTempogramFrames {
                onsetHistory.removeFirst()
                dtHistory.removeFirst()
            }

            recentOnsetHistory.append(onset)
            if recentOnsetHistory.count > maxRecentOnsetFrames {
                recentOnsetHistory.removeFirst()
            }

            // Track percussive punchiness via top-3 peak onset-to-sustained crest over the ~1.5s window
            // (real beats only occupy ~5-10% of 30Hz frames, so percentile-88 reads zero on slow/mid songs).
            let sustainedLog = max(0.08, logBass * 0.5 + logMid * 0.35 + logHigh * 0.15)
            let instantPunch = min(1.0, (onset / sustainedLog) * 1.25)
            onsetPeakHistory.append(instantPunch)
            if onsetPeakHistory.count > maxRecentOnsetFrames {
                onsetPeakHistory.removeFirst()
            }
            let topSlice = onsetPeakHistory.sorted(by: >).prefix(3)
            let targetPunch = topSlice.isEmpty ? 0.35 : (topSlice.reduce(0, +) / Double(topSlice.count))
            smoothedPunchiness += (targetPunch - smoothedPunchiness) * (1.0 - exp(-clampedDT * 2.4))

            // Evaluate multi-band comb autocorrelation tempogram every ~0.20s once >= 2.5s of music is buffered.
            framesSinceTempogram += 1
            if framesSinceTempogram >= 6 && onsetHistory.count >= 75 {
                framesSinceTempogram = 0
                updateTempoEstimate()
            }

            // Tempo-adaptive onset peak trigger so slow ballads never double-trigger and fast songs never drop beats.
            let avgOnset = recentOnsetHistory.reduce(0, +) / Double(max(1, recentOnsetHistory.count))
            let adaptiveThreshold = max(0.085, avgOnset * 1.85)
            let expectedPeriod = 60.0 / smoothedBPM
            let adaptiveMinInterval = min(max(expectedPeriod * 0.58, 0.25), 0.64)
            let sinceLastBeat = elapsedTime - lastBeatTime

            if onset > adaptiveThreshold && sinceLastBeat >= adaptiveMinInterval {
                lastBeatTime = elapsedTime
                beatSerial &+= 1
                let excess = (onset - adaptiveThreshold) / max(0.12, adaptiveThreshold * 1.35)
                latestBeatStrength = min(1.0, max(0.25, 0.35 + excess * 0.65))
            }
        }

        // Smooth loudness envelope (VU-meter feel) so amplitude glides organically.
        let normalizedTarget: Double
        if isActive {
            let weighted = safeBass * 0.52 + safeMid * 0.32 + safeFull * 0.16
            normalizedTarget = min(1.0, max(0.28, weighted * 7.4))
        } else {
            normalizedTarget = 0
        }
        let energyRate = isActive ? 2.6 : 2.1
        smoothedEnergy += (normalizedTarget - smoothedEnergy) * (1.0 - exp(-clampedDT * energyRate))
        if smoothedEnergy < 0.005 {
            smoothedEnergy = 0
        }

        let targetTempoNorm = MusicRhythmFrame.computeTempoNorm(bpm: smoothedBPM, punchiness: smoothedPunchiness)
        let normRate = isActive ? 2.8 : 2.0
        smoothedTempoNorm += (targetTempoNorm - smoothedTempoNorm) * (1.0 - exp(-clampedDT * normRate))

        return MusicRhythmFrame(
            energy: smoothedEnergy,
            beatSerial: beatSerial,
            beatStrength: latestBeatStrength,
            isActive: isActive,
            estimatedBPM: smoothedBPM,
            punchiness: smoothedPunchiness,
            tempoNorm: smoothedTempoNorm
        )
    }

    // MARK: - Recency-Weighted Harmonic Comb Autocorrelation Tempogram

    private mutating func updateTempoEstimate() {
        let n = onsetHistory.count
        let totalDuration = dtHistory.reduce(0, +)
        guard n >= 60, totalDuration > 1.5 else { return }

        let fps = min(max(Double(n) / totalDuration, 20.0), 45.0)
        let lagMin = max(8, Int(floor((60.0 / maxBPM) * fps)))
        let lagMax = min(n / 2 - 2, Int(ceil((60.0 / minBPM) * fps)))
        guard lagMax > lagMin + 2 else { return }

        // Recency-weighted mean subtraction eliminates constant steady-state DC energy
        // while letting a newly switched song dominate the tempogram within ~2.5-3.5 seconds.
        var weights = [Double](repeating: 1.0, count: n)
        var weightSum = 0.0
        var weightedMean = 0.0
        for i in 0..<n {
            let ageRatio = Double(i) / Double(max(1, n - 1)) // 0 = oldest, 1 = newest
            let w = 0.28 + 0.72 * ageRatio * ageRatio
            weights[i] = w
            weightSum += w
            weightedMean += onsetHistory[i] * w
        }
        weightedMean /= max(1e-9, weightSum)

        var centered = [Double](repeating: 0, count: n)
        var r0 = 0.0
        for i in 0..<n {
            let v = onsetHistory[i] - weightedMean
            centered[i] = v
            r0 += weights[i] * v * v
        }
        r0 /= max(1e-9, weightSum)

        // Purely flat / ambient audio with virtually no rhythmic modulation -> calm lyrical sway (~70 BPM).
        guard r0 > 0.0012 else {
            smoothedBPM += (70.0 - smoothedBPM) * 0.14
            shiftCandidateBPM = nil
            shiftCandidateStreak = 0
            return
        }

        // Precompute recency-weighted normalized autocorrelation R(L) up to 3*lagMax (bounded by n - 12).
        let maxComputedLag = min(n - 12, lagMax * 3)
        var normR = [Double](repeating: 0, count: maxComputedLag + 1)
        for lag in lagMin...maxComputedLag {
            var acc = 0.0
            var wAcc = 0.0
            for i in lag..<n {
                let w = weights[i]
                acc += w * centered[i] * centered[i - lag]
                wAcc += w
            }
            normR[lag] = wAcc > 0 ? (acc / wAcc) / r0 : 0
        }

        var bestLag = lagMin
        var bestScore = -Double.infinity
        for lag in lagMin...lagMax {
            // Normalize comb harmonic sum by available weights so shorter lags (double-tempo)
            // NEVER get an unfair bonus when 2*lag or 3*lag exceeds the rolling buffer.
            let r1 = normR[lag]
            var combSum = r1
            var combWeight = 1.0
            if lag * 2 <= maxComputedLag {
                combSum += 0.35 * max(0, normR[lag * 2])
                combWeight += 0.35
            }
            if lag * 3 <= maxComputedLag {
                combSum += 0.15 * max(0, normR[lag * 3])
                combWeight += 0.15
            }
            let comb = combSum / combWeight

            // Broad perceptual prior centered near ~96 BPM so slow ballads (60-80 BPM) are never pulled
            // toward 140+ BPM double-time subdivisions while true fast tracks still score cleanly.
            let candidateBPM = (60.0 * fps) / Double(lag)
            let octaveOffset = log2(candidateBPM / 96.0)
            let prior = exp(-0.5 * (octaveOffset / 0.80) * (octaveOffset / 0.80))
            let score = comb * (0.76 + 0.24 * prior)

            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }

        let bestRawR = normR[bestLag]
        guard bestRawR >= 0.14 else {
            // Very soft lyrical / ambient music without clear periodic beat -> drift gently toward slow sway.
            smoothedBPM += (68.0 - smoothedBPM) * 0.10
            shiftCandidateBPM = nil
            shiftCandidateStreak = 0
            return
        }

        // Octave disambiguation (upward): ONLY jump to half-lag (double BPM <= 154) when the half-lag
        // has a genuinely EQUAL-STRENGTH pulse (>= 0.86 of bestRawR), preventing 8th-note hi-hats,
        // guitar strums, or piano arpeggios from doubling a 70-80 BPM ballad into 140-160 BPM.
        var chosenLag = bestLag
        let approxHalfLag = Double(bestLag) * 0.5
        let halfLo = max(lagMin, Int(floor(approxHalfLag)) - 1)
        let halfHi = min(lagMax, Int(ceil(approxHalfLag)) + 1)
        if halfLo <= halfHi && approxHalfLag >= Double(lagMin) {
            var bestHalfLag = halfLo
            var bestHalfR = normR[halfLo]
            if halfHi > halfLo {
                for l in (halfLo + 1)...halfHi where normR[l] > bestHalfR {
                    bestHalfR = normR[l]
                    bestHalfLag = l
                }
            }
            let halfBPM = (60.0 * fps) / Double(bestHalfLag)
            if halfBPM <= 154.0 && bestHalfR >= bestRawR * 0.86 && bestHalfR >= 0.26 {
                chosenLag = bestHalfLag
            }
        }

        // Octave disambiguation (downward): if chosen tempo > 124 BPM yet every OTHER beat (2*lag)
        // is noticeably stronger (> 1.15x), the faster peak is an 8th-note subdivision -> lock to true half-speed tactus.
        let chosenBPMPre = (60.0 * fps) / Double(chosenLag)
        if chosenBPMPre > 124.0 {
            let approxDbl = chosenLag * 2
            let dblLo = max(lagMin, approxDbl - 1)
            let dblHi = min(lagMax, approxDbl + 1)
            if dblLo <= dblHi && approxDbl <= lagMax {
                var bestDblLag = dblLo
                var bestDblR = normR[dblLo]
                if dblHi > dblLo {
                    for l in (dblLo + 1)...dblHi where normR[l] > bestDblR {
                        bestDblR = normR[l]
                        bestDblLag = l
                    }
                }
                if bestDblR > normR[chosenLag] * 1.15 {
                    chosenLag = bestDblLag
                }
            }
        }

        // Parabolic peak interpolation around chosenLag for sub-BPM precision.
        var refinedLag = Double(chosenLag)
        if chosenLag > lagMin && chosenLag < lagMax {
            let yL = normR[chosenLag - 1]
            let yC = normR[chosenLag]
            let yR = normR[chosenLag + 1]
            let denom = yL - 2.0 * yC + yR
            if abs(denom) > 1e-6 {
                let delta = min(max(0.5 * (yL - yR) / denom, -0.5), 0.5)
                refinedLag += delta
            }
        }

        let detectedBPM = min(max((60.0 * fps) / max(1.0, refinedLag), minBPM), maxBPM)

        if !hasTempoLock {
            // Snap rapidly to the song's genuine tempo on first lock.
            smoothedBPM += (detectedBPM - smoothedBPM) * 0.85
            hasTempoLock = true
            shiftCandidateBPM = nil
            shiftCandidateStreak = 0
            return
        }

        let relativeDiff = abs(detectedBPM - smoothedBPM) / max(1.0, smoothedBPM)
        if relativeDiff > 0.12 {
            // Require 3 consistent detections (~0.6s) before rapidly tracking a track/section tempo switch,
            // preventing single drum fills from jerking the tempo while still adapting within ~2.5-3.5s on next-song.
            if let prevCand = shiftCandidateBPM, abs(detectedBPM - prevCand) / max(1.0, prevCand) <= 0.10 {
                shiftCandidateStreak += 1
                shiftCandidateBPM = prevCand * 0.5 + detectedBPM * 0.5
            } else {
                shiftCandidateBPM = detectedBPM
                shiftCandidateStreak = 1
            }

            if shiftCandidateStreak >= 3 {
                smoothedBPM += (detectedBPM - smoothedBPM) * 0.52
            } else {
                smoothedBPM += (detectedBPM - smoothedBPM) * 0.08
            }
        } else {
            shiftCandidateBPM = nil
            shiftCandidateStreak = 0
            smoothedBPM += (detectedBPM - smoothedBPM) * 0.24
        }
    }
}
