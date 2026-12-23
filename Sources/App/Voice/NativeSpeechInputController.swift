import AVFoundation
import Foundation
import Observation
import Speech

/// Native macOS Speech-to-Text controller (on-device ANE when available, zero third-party models)
/// providing 1-click microphone dictation right inside Vesper's chat card composer.
@Observable
@MainActor
final class NativeSpeechInputController {
    private(set) var isListening: Bool = false
    private(set) var statusMessage: String?

    var onTranscriptUpdate: ((String) -> Void)?
    var onListeningStateChanged: ((Bool) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var baseTextPrefix: String = ""

    func toggleListening(existingComposerText: String) {
        if isListening {
            stopListening()
        } else {
            startListening(existingComposerText: existingComposerText)
        }
    }

    func startListening(existingComposerText: String) {
        stopListening()
        statusMessage = nil
        baseTextPrefix = existingComposerText.trimmingCharacters(in: .whitespacesAndNewlines)

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch authStatus {
                case .authorized:
                    self.requestMicrophoneAndBegin()
                case .denied, .restricted:
                    self.statusMessage = "请在「系统设置 → 隐私与安全性 → 语音识别」允许 Vesper。"
                case .notDetermined:
                    self.statusMessage = "语音识别权限尚未授予。"
                @unknown default:
                    self.statusMessage = "无法开启语音识别。"
                }
            }
        }
    }

    func stopListening() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        if isListening {
            isListening = false
            onListeningStateChanged?(false)
        }
    }

    private func requestMicrophoneAndBegin() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard granted else {
                    self.statusMessage = "请在「系统设置 → 隐私与安全性 → 麦克风」允许 Vesper。"
                    return
                }
                self.beginRecognitionSession()
            }
        }
    }

    private func beginRecognitionSession() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            statusMessage = "系统语音识别服务当前不可用。"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        Self.installNonisolatedMicTap(on: inputNode, format: format, request: request)

        do {
            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.isListening = true
            self.statusMessage = nil
            self.onListeningStateChanged?(true)
        } catch {
            self.statusMessage = "麦克风启动失败：\(error.localizedDescription)"
            stopListening()
            return
        }

        let prefix = baseTextPrefix
        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errMsg = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }
                if let text, !text.isEmpty {
                    let combined = prefix.isEmpty ? text : "\(prefix) \(text)"
                    self.onTranscriptUpdate?(combined)
                }
                if isFinal || errMsg != nil {
                    self.stopListening()
                }
            }
        }
    }

    /// Runs strictly off `@MainActor` so Swift 6 concurrency checks never trap on CoreAudio's realtime input thread.
    private nonisolated static func installNonisolatedMicTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }
}
