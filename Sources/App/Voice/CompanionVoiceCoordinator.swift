import AVFoundation
import Foundation
import Observation
import VesperCore

/// Coordinates streaming sentence-by-sentence TTS synthesis, crash-safe `AVAudioPlayer` playback
/// with 30Hz hardware dB metering lip-sync (`ParamMouthOpenY` + `ParamMouthForm`), and instant barge-in.
@Observable
@MainActor
final class CompanionVoiceCoordinator: NSObject, AVAudioPlayerDelegate {
    let settingsStore: SettingsStore

    private(set) var isSpeaking: Bool = false
    private(set) var lastError: String?

    /// Emits `(openY: 0...0.96, vowelFormDelta: -0.25...0.30)` at ~30Hz while voice audio is playing.
    var onAudioLipSync: ((Double, Double) -> Void)?

    private var splitter = TTSSentenceSplitter()
    private var turnToken: UUID = UUID()
    private var queuedTasks: [Task<TTSAudioClip?, Never>] = []
    private var playbackLoopTask: Task<Void, Never>?

    private var audioPlayer: AVAudioPlayer?
    private var playbackContinuation: CheckedContinuation<Void, Never>?
    private var meterTimer: Timer?
    private var smoothedOpenY: Double = 0
    private var smoothedForm: Double = 0

    init(settingsStore: SettingsStore = .shared) {
        self.settingsStore = settingsStore
        super.init()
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

        stopMeterTimer()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil

        if let cont = playbackContinuation {
            playbackContinuation = nil
            cont.resume()
        }

        smoothedOpenY = 0
        smoothedForm = 0
        if isSpeaking {
            isSpeaking = false
        }
        onAudioLipSync?(0, 0)
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        _ = flag
        Task { @MainActor [weak self] in
            self?.finishCurrentClip()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let msg = error?.localizedDescription
        Task { @MainActor [weak self] in
            if let msg {
                self?.lastError = msg
            }
            self?.finishCurrentClip()
        }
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
                await self.playClipWithMetering(clip, token: token)
            }
            if self.turnToken == token {
                self.stopMeterTimer()
                self.isSpeaking = false
                self.smoothedOpenY = 0
                self.smoothedForm = 0
                self.onAudioLipSync?(0, 0)
                self.playbackLoopTask = nil
            }
        }
    }

    private func playClipWithMetering(_ clip: TTSAudioClip, token: UUID) async {
        do {
            let player = try AVAudioPlayer(data: clip.data)
            player.delegate = self
            player.isMeteringEnabled = true
            player.prepareToPlay()

            self.audioPlayer = player
            self.isSpeaking = true
            startMeterTimer()

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.playbackContinuation = continuation
                if !player.play() {
                    self.finishCurrentClip()
                }
            }

            if turnToken == token {
                onAudioLipSync?(0, 0)
            }
        } catch {
            lastError = error.localizedDescription
            stopMeterTimer()
        }
    }

    private func finishCurrentClip() {
        stopMeterTimer()
        audioPlayer?.delegate = nil
        audioPlayer = nil
        if let cont = playbackContinuation {
            playbackContinuation = nil
            cont.resume()
        }
    }

    private func startMeterTimer() {
        stopMeterTimer()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleAudioMeters()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func sampleAudioMeters() {
        guard let player = audioPlayer, player.isPlaying else { return }
        player.updateMeters()
        let avgDB = Double(player.averagePower(forChannel: 0))
        let peakDB = Double(player.peakPower(forChannel: 0))

        // Map -44 dB .. -6 dB cleanly into [0.0, 0.62] gentle VBridger mouth opening
        // so quiet pauses close lips fully and normal voice never stretches into a wide yawn.
        let normLevel = min(max((avgDB + 44.0) / 38.0, 0.0), 1.0)
        let targetOpen = normLevel < 0.05 ? 0.0 : pow(normLevel, 1.45) * 0.62

        // Crest factor (peak - avg dB) smoothly shapes wide (A/I/E) vs rounded (O/U) vowels.
        let crest = min(max(peakDB - avgDB, 0.0), 18.0)
        let targetForm = normLevel > 0.08 ? min(max((crest - 6.8) * 0.036, -0.28), 0.28) : 0.0

        let alpha = targetOpen > smoothedOpenY ? 0.42 : 0.26
        smoothedOpenY += (targetOpen - smoothedOpenY) * alpha
        smoothedForm += (targetForm - smoothedForm) * 0.24

        onAudioLipSync?(smoothedOpenY, smoothedForm)
    }
}
