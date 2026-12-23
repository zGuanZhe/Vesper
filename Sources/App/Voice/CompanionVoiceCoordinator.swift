import AVFoundation
import Foundation
import Observation
import VesperCore

/// Coordinates streaming sentence-by-sentence TTS synthesis, sequential `AVAudioEngine` playback,
/// real-time RMS + zero-crossing-rate audio lip-sync telemetry, and instant barge-in cancellation.
@Observable
@MainActor
final class CompanionVoiceCoordinator {
    let settingsStore: SettingsStore

    private(set) var isSpeaking: Bool = false
    private(set) var lastError: String?

    /// Emits `(openY: 0...1, vowelFormDelta: -0.25...0.35)` at ~30Hz while voice audio is playing.
    var onAudioLipSync: ((Double, Double) -> Void)?

    private var splitter = TTSSentenceSplitter()
    private var turnToken: UUID = UUID()
    private var queuedTasks: [Task<TTSAudioClip?, Never>] = []
    private var playbackLoopTask: Task<Void, Never>?

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var tempAudioFiles: [URL] = []

    init(settingsStore: SettingsStore = .shared) {
        self.settingsStore = settingsStore
    }

    var isVoiceEnabled: Bool {
        settingsStore.settings.ttsBackend != .off && settingsStore.settings.companionPersonaEnabled
    }

    func beginAssistantTurn(actionTag: String?) {
        stopImmediately()
        guard actionTag != "translate", isVoiceEnabled else { return }
        splitter = TTSSentenceSplitter()
        turnToken = UUID()
    }

    func pushAssistantDelta(_ delta: String, actionTag: String?) {
        guard actionTag != "translate", isVoiceEnabled else { return }
        let sentences = splitter.push(delta)
        for sentence in sentences {
            enqueueSentence(sentence)
        }
    }

    func finishAssistantTurn(actionTag: String?) {
        guard actionTag != "translate", isVoiceEnabled else { return }
        let trailing = splitter.finish()
        for sentence in trailing {
            enqueueSentence(sentence)
        }
    }

    /// Speaks a single short sample line immediately (used by Settings voice test button).
    func speakSample(_ text: String) {
        stopImmediately()
        guard settingsStore.settings.ttsBackend != .off else { return }
        turnToken = UUID()
        enqueueSentence(text)
    }

    /// Instant barge-in: cancels pending synthesis, stops playback immediately, and zeros lip-sync.
    func stopImmediately() {
        turnToken = UUID()
        splitter = TTSSentenceSplitter()
        for task in queuedTasks {
            task.cancel()
        }
        queuedTasks.removeAll()
        playbackLoopTask?.cancel()
        playbackLoopTask = nil

        playerNode?.stop()
        if let engine = audioEngine, engine.isRunning {
            engine.mainMixerNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        playerNode = nil
        cleanupTempFiles()

        if isSpeaking {
            isSpeaking = false
        }
        onAudioLipSync?(0, 0)
    }

    // MARK: - Synthesis & Sequential Playback Queue

    private func enqueueSentence(_ sentence: String) {
        let settings = settingsStore.settings
        guard let provider = TTSProviderFactory.makeProvider(for: settings.ttsBackend) else { return }
        let apiKey = settingsStore.apiKey
        let token = turnToken

        let synthTask = Task<TTSAudioClip?, Never> {
            do {
                let clip = try await provider.synthesize(text: sentence, settings: settings, apiKey: apiKey)
                return Task.isCancelled ? nil : clip
            } catch {
                // Graceful fallback to offline system voice if Edge-TTS has transient network failure.
                if settings.ttsBackend == .edgeTTS, !Task.isCancelled {
                    if let fallback = try? await SystemSayTTSProvider().synthesize(text: sentence, settings: settings, apiKey: "") {
                        return fallback
                    }
                }
                await MainActor.run { [weak self] in
                    guard let self, self.turnToken == token else { return }
                    self.lastError = error.localizedDescription
                }
                return nil
            }
        }
        queuedTasks.append(synthTask)
        ensurePlaybackLoop(for: token)
    }

    private func ensurePlaybackLoop(for token: UUID) {
        guard playbackLoopTask == nil else { return }
        playbackLoopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastError = nil
            while !Task.isCancelled, self.turnToken == token, !self.queuedTasks.isEmpty {
                let nextTask = self.queuedTasks.removeFirst()
                guard let clip = await nextTask.value, !Task.isCancelled, self.turnToken == token else {
                    continue
                }
                await self.playClipWithLipSync(clip, token: token)
            }
            if self.turnToken == token {
                self.teardownEngine()
                self.isSpeaking = false
                self.onAudioLipSync?(0, 0)
                self.playbackLoopTask = nil
            }
        }
    }

    private func playClipWithLipSync(_ clip: TTSAudioClip, token: UUID) async {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-play-\(UUID().uuidString).\(clip.fileExtension)")
        do {
            try clip.data.write(to: tmpURL, options: .atomic)
            tempAudioFiles.append(tmpURL)
            let audioFile = try AVAudioFile(forReading: tmpURL)
            let (engine, player) = try ensureAudioEngine(for: audioFile.processingFormat)

            isSpeaking = true
            if !engine.isRunning {
                try engine.start()
            }

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                player.scheduleFile(audioFile, at: nil, completionCallbackType: .dataPlayedBack) { _ in
                    continuation.resume()
                }
                if !player.isPlaying {
                    player.play()
                }
            }

            if turnToken == token {
                onAudioLipSync?(0, 0)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func ensureAudioEngine(for format: AVAudioFormat) throws -> (AVAudioEngine, AVAudioPlayerNode) {
        if let engine = audioEngine, let player = playerNode {
            return (engine, player)
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        let tapFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        let emitCallback = onAudioLipSync
        let meterBox = LipSyncMeterState()

        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { buffer, _ in
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frameCount = Int(buffer.frameLength)
            guard frameCount > 0 else { return }

            var sumSquares: Float = 0
            var zeroCrossings = 0
            var prev = channelData[0]
            for i in 0..<frameCount {
                let sample = channelData[i]
                sumSquares += sample * sample
                if (sample >= 0 && prev < 0) || (sample < 0 && prev >= 0) {
                    zeroCrossings += 1
                }
                prev = sample
            }
            let rms = sqrt(sumSquares / Float(frameCount))
            // Map speech RMS (~0.015..0.22) smoothly to mouth opening [0, 0.96].
            let rawOpen = Double(min(max((rms - 0.012) * 5.2, 0.0), 0.96))
            // Zero-crossing rate distinguishes round low-freq vowels (O/U) from crisp front vowels (I/E/S).
            let zcr = Double(zeroCrossings) / Double(frameCount)
            let rawForm = min(max((zcr - 0.09) * 2.4, -0.25), 0.30)

            let (smoothedOpen, smoothedForm, shouldEmit) = meterBox.update(openY: rawOpen, form: rawForm)
            if shouldEmit, let emitCallback {
                Task { @MainActor in
                    emitCallback(smoothedOpen, smoothedForm)
                }
            }
        }

        self.audioEngine = engine
        self.playerNode = player
        return (engine, player)
    }

    private func teardownEngine() {
        playerNode?.stop()
        if let engine = audioEngine {
            engine.mainMixerNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        playerNode = nil
        cleanupTempFiles()
    }

    private func cleanupTempFiles() {
        for url in tempAudioFiles {
            try? FileManager.default.removeItem(at: url)
        }
        tempAudioFiles.removeAll()
    }
}

/// Thread-safe audio tap smoothing & ~30Hz rate limiter for lip-sync telemetry.
private final class LipSyncMeterState: @unchecked Sendable {
    private let lock = NSLock()
    private var openY: Double = 0
    private var form: Double = 0
    private var lastEmit: CFAbsoluteTime = 0

    func update(openY targetOpen: Double, form targetForm: Double) -> (Double, Double, Bool) {
        lock.lock()
        defer { lock.unlock() }
        // Fast attack, gentle release for crisp natural speech articulation.
        let alpha = targetOpen > openY ? 0.55 : 0.32
        openY += (targetOpen - openY) * alpha
        form += (targetForm - form) * 0.28

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastEmit >= 0.032 {
            lastEmit = now
            return (openY, form, true)
        }
        return (openY, form, false)
    }
}
