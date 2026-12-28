import Foundation

/// Configuration fingerprint determining whether an idle warm `agy --input-format stream-json`
/// worker can be reused directly without cold-booting a new CLI process.
public struct AntigravityWorkerConfig: Sendable, Equatable {
    public let binaryPath: String
    public let model: String
    public let mode: String
    public let workingDirectory: String
    public let agentName: String?
    public let disableSlashCommands: Bool
    public let sessionSettingsJSON: String?

    public init(
        binaryPath: String,
        model: String,
        mode: String,
        workingDirectory: String,
        agentName: String?,
        disableSlashCommands: Bool,
        sessionSettingsJSON: String?
    ) {
        self.binaryPath = binaryPath
        self.model = model
        self.mode = mode
        self.workingDirectory = workingDirectory
        self.agentName = agentName
        self.disableSlashCommands = disableSlashCommands
        self.sessionSettingsJSON = sessionSettingsJSON
    }
}

/// Manages persistent warm `agy --input-format stream-json --output-format stream-json` workers
/// keyed by Vesper card window ID so Turn 1 can pre-warm while the user types and Turn 2+
/// executes with near-zero startup latency while preserving `cua_repl` state across turns.
public final class AntigravityWarmSessionPool: @unchecked Sendable {
    public static let shared = AntigravityWarmSessionPool()

    private let lock = NSLock()
    private var workers: [UUID: WarmWorker] = [:]
    private let maxIdleSeconds: TimeInterval = 12 * 60

    public init() {}

    /// Spawns a warm worker in the background if none matches the requested config yet.
    public func prewarm(
        sessionKey: UUID,
        config: AntigravityWorkerConfig,
        resumeConversationID: String? = nil
    ) {
        guard FileManager.default.isExecutableFile(atPath: config.binaryPath) else { return }
        if config.agentName == AntigravityComputerUseProfile.agentName {
            AntigravityComputerUseProfile.ensureInstalled()
        }

        var oldWorkerToTerminate: WarmWorker?
        let shouldSpawn: Bool
        lock.lock()
        reapStaleWorkersLocked()
        if let existing = workers[sessionKey],
           existing.canReuse(for: config, requestedConversationID: resumeConversationID) {
            shouldSpawn = false
        } else {
            oldWorkerToTerminate = workers.removeValue(forKey: sessionKey)
            shouldSpawn = true
        }
        lock.unlock()

        oldWorkerToTerminate?.terminate()
        guard shouldSpawn else { return }

        guard let worker = try? WarmWorker(config: config, resumeConversationID: resumeConversationID) else {
            return
        }

        var raceOld: WarmWorker?
        lock.lock()
        if let current = workers[sessionKey],
           current.canReuse(for: config, requestedConversationID: resumeConversationID) {
            raceOld = worker
        } else {
            raceOld = workers.updateValue(worker, forKey: sessionKey)
        }
        lock.unlock()
        raceOld?.terminate()
    }

    /// Streams one turn through a matching warm worker (or spawns one on demand).
    public func streamTurn(
        sessionKey: UUID,
        config: AntigravityWorkerConfig,
        prompt: String,
        resumeConversationID: String?
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        guard FileManager.default.isExecutableFile(atPath: config.binaryPath) else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: AIError.cliUnavailable(config.binaryPath))
            }
        }
        if config.agentName == AntigravityComputerUseProfile.agentName {
            AntigravityComputerUseProfile.ensureInstalled()
        }

        var staleWorker: WarmWorker?
        var chosenWorker: WarmWorker?

        lock.lock()
        reapStaleWorkersLocked()
        if let existing = workers[sessionKey],
           existing.canReuse(for: config, requestedConversationID: resumeConversationID),
           existing.tryReserveForTurn() {
            chosenWorker = existing
        } else {
            staleWorker = workers.removeValue(forKey: sessionKey)
        }
        lock.unlock()

        staleWorker?.terminate()

        if chosenWorker == nil {
            do {
                let fresh = try WarmWorker(config: config, resumeConversationID: resumeConversationID)
                _ = fresh.tryReserveForTurn()
                var replaced: WarmWorker?
                lock.lock()
                replaced = workers.updateValue(fresh, forKey: sessionKey)
                lock.unlock()
                replaced?.terminate()
                chosenWorker = fresh
            } catch {
                return AsyncThrowingStream { continuation in
                    continuation.finish(throwing: AIError.providerMessage("启动 Antigravity 失败：\(error.localizedDescription)"))
                }
            }
        }

        guard let worker = chosenWorker else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: AIError.providerMessage("无法创建 Antigravity 会话进程。"))
            }
        }

        return worker.executeReservedTurn(prompt: prompt) { [weak self, weak worker] in
            guard let self, let worker else { return }
            self.removeIfIdentical(sessionKey: sessionKey, worker: worker)
        }
    }

    public func invalidate(sessionKey: UUID) {
        lock.lock()
        let removed = workers.removeValue(forKey: sessionKey)
        lock.unlock()
        removed?.terminate()
    }

    public func shutdownAll() {
        lock.lock()
        let all = Array(workers.values)
        workers.removeAll()
        lock.unlock()
        for worker in all {
            worker.terminate()
        }
    }

    private func removeIfIdentical(sessionKey: UUID, worker: WarmWorker) {
        lock.lock()
        if workers[sessionKey] === worker {
            workers.removeValue(forKey: sessionKey)
        }
        lock.unlock()
    }

    private func reapStaleWorkersLocked() {
        let now = Date()
        var expired: [WarmWorker] = []
        for (key, worker) in workers {
            if !worker.isAlive || (!worker.isBusy && now.timeIntervalSince(worker.lastActivityAt) > maxIdleSeconds) {
                expired.append(worker)
                workers.removeValue(forKey: key)
            }
        }
        for worker in expired {
            worker.terminate()
        }
    }

    // MARK: - Persistent NDJSON Subprocess Worker

    private final class WarmWorker: @unchecked Sendable {
        let config: AntigravityWorkerConfig
        private let process: Process
        private let stdinHandle: FileHandle
        private let stdoutHandle: FileHandle
        private let stderrHandle: FileHandle
        private let stateLock = NSLock()
        private let readerQueue = DispatchQueue(label: "com.guan.Vesper.agy-stream-reader", qos: .userInitiated)
        private let stderrQueue = DispatchQueue(label: "com.guan.Vesper.agy-stderr-reader", qos: .utility)

        private var _isAlive = true
        private var _isBusy = false
        private var _hasCompletedTurn = false
        private var _conversationID: String?
        private var _lastActivityAt = Date()
        private var _activeContinuation: AsyncThrowingStream<StreamEvent, Error>.Continuation?
        private var _emittedTextInTurn = false
        private var _stderrTail = ""

        var isAlive: Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _isAlive && process.isRunning
        }

        var isBusy: Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _isBusy
        }

        var lastActivityAt: Date {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _lastActivityAt
        }

        init(config: AntigravityWorkerConfig, resumeConversationID: String?) throws {
            self.config = config
            self._conversationID = resumeConversationID?.trimmingCharacters(in: .whitespacesAndNewlines)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: config.binaryPath)
            process.arguments = AntigravityStreamParser.buildCLIArguments(
                prompt: "",
                model: config.model,
                mode: config.mode,
                resumeConversationID: resumeConversationID,
                agentName: config.agentName,
                disableSlashCommands: config.disableSlashCommands,
                sessionSettingsJSON: config.sessionSettingsJSON,
                useStreamingStdin: true
            )

            let cwd = AntigravityProvider.resolvedWorkingDirectory(config.workingDirectory)
            if FileManager.default.fileExists(atPath: cwd.path) {
                process.currentDirectoryURL = cwd
            }

            var env = ProcessInfo.processInfo.environment
            let extraPath = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
            env["PATH"] = extraPath + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            env["VESPER_EMBEDDED_CALLER"] = "1"
            if config.agentName == AntigravityComputerUseProfile.agentName {
                // Skip heavy ~3.5k-token agy-soul persona/memory injection for lean high-speed CU turns
                // without touching the user's global agy-soul plugin files or main Antigravity sessions.
                let emptySoulDir = AntigravityProvider.ensureEmptySoulDir()
                env["AGY_SOUL_DATA_DIR"] = emptySoulDir
            }
            process.environment = env

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()

            self.process = process
            self.stdinHandle = stdinPipe.fileHandleForWriting
            self.stdoutHandle = stdoutPipe.fileHandleForReading
            self.stderrHandle = stderrPipe.fileHandleForReading

            startBackgroundReaders()
        }

        func canReuse(for requestedConfig: AntigravityWorkerConfig, requestedConversationID: String?) -> Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            guard _isAlive && process.isRunning && !_isBusy else { return false }
            guard config == requestedConfig else { return false }

            let trimmedRequested = requestedConversationID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmedRequested.isEmpty {
                // Only reuse an untouched pre-warmed worker for a brand-new conversation.
                return !_hasCompletedTurn
            }
            return _conversationID == trimmedRequested
        }

        func tryReserveForTurn() -> Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            guard _isAlive && process.isRunning && !_isBusy else { return false }
            _isBusy = true
            _emittedTextInTurn = false
            _lastActivityAt = Date()
            return true
        }

        func executeReservedTurn(
            prompt: String,
            onProcessDied: @escaping @Sendable () -> Void
        ) -> AsyncThrowingStream<StreamEvent, Error> {
            AsyncThrowingStream { continuation in
                guard let encoded = AntigravityStreamParser.encodeStreamInputPrompt(prompt) else {
                    stateLock.lock()
                    _isBusy = false
                    stateLock.unlock()
                    continuation.finish(throwing: AIError.providerMessage("无法序列化 Antigravity 输入消息。"))
                    return
                }

                var cachedCID: String?
                stateLock.lock()
                guard _isAlive && process.isRunning else {
                    _isBusy = false
                    stateLock.unlock()
                    onProcessDied()
                    continuation.finish(throwing: AIError.providerMessage("Antigravity 会话进程已提前退出。"))
                    return
                }
                _activeContinuation = continuation
                _emittedTextInTurn = false
                cachedCID = _conversationID
                stateLock.unlock()

                if let cachedCID, !cachedCID.isEmpty {
                    continuation.yield(.externalSessionID(cachedCID))
                }

                do {
                    try stdinHandle.write(contentsOf: encoded)
                } catch {
                    stateLock.lock()
                    _activeContinuation = nil
                    _isBusy = false
                    _isAlive = false
                    stateLock.unlock()
                    terminate()
                    onProcessDied()
                    continuation.finish(throwing: AIError.providerMessage("写入 Antigravity 输入通道失败：\(error.localizedDescription)"))
                    return
                }

                continuation.onTermination = { [weak self] _ in
                    guard let self else { return }
                    var shouldKill = false
                    self.stateLock.lock()
                    if self._activeContinuation != nil {
                        // Cancelled mid-turn by user (Esc / Stop) -> terminate immediately to halt active CU steps.
                        self._activeContinuation = nil
                        self._isBusy = false
                        shouldKill = true
                    }
                    self.stateLock.unlock()
                    if shouldKill {
                        self.terminate()
                        onProcessDied()
                    }
                }
            }
        }

        func terminate() {
            stateLock.lock()
            let pending = _activeContinuation
            _activeContinuation = nil
            _isBusy = false
            _isAlive = false
            stateLock.unlock()

            try? stdinHandle.close()
            if process.isRunning {
                process.terminate()
            }
            pending?.finish(throwing: AIError.cancelled)
        }

        private func startBackgroundReaders() {
            stderrQueue.async { [weak self] in
                guard let self else { return }
                while true {
                    let chunk = self.stderrHandle.availableData
                    if chunk.isEmpty { break }
                    if let text = String(data: chunk, encoding: .utf8), !text.isEmpty {
                        self.stateLock.lock()
                        self._stderrTail.append(text)
                        if self._stderrTail.count > 1200 {
                            self._stderrTail = String(self._stderrTail.suffix(1000))
                        }
                        self.stateLock.unlock()
                    }
                }
            }

            readerQueue.async { [weak self] in
                guard let self else { return }
                var buffer = Data()
                let newline = UInt8(0x0A)

                while true {
                    let chunk = self.stdoutHandle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let nlIndex = buffer.firstIndex(of: newline) {
                        let lineData = buffer[..<nlIndex]
                        buffer.removeSubrange(...nlIndex)
                        if let line = String(data: lineData, encoding: .utf8) {
                            self.handleStdoutLine(line)
                        }
                    }
                }
                if !buffer.isEmpty, let tail = String(data: buffer, encoding: .utf8) {
                    self.handleStdoutLine(tail)
                }

                self.process.waitUntilExit()
                let exitStatus = self.process.terminationStatus

                self.stateLock.lock()
                let pending = self._activeContinuation
                let emitted = self._emittedTextInTurn
                let stderrText = self._stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
                self._activeContinuation = nil
                self._isBusy = false
                self._isAlive = false
                self.stateLock.unlock()

                if let pending {
                    if exitStatus != 0 && !emitted {
                        let msg = stderrText.isEmpty
                            ? "Antigravity CLI 退出异常（exit \(exitStatus)）。"
                            : String(stderrText.prefix(240))
                        pending.finish(throwing: AIError.providerMessage(msg))
                    } else if emitted {
                        pending.yield(.finished)
                        pending.finish()
                    } else {
                        pending.finish(throwing: AIError.emptyResponse)
                    }
                }
            }
        }

        private func handleStdoutLine(_ line: String) {
            stateLock.lock()
            let alreadyEmitted = _emittedTextInTurn
            let continuation = _activeContinuation
            stateLock.unlock()

            let parsed = AntigravityStreamParser.parseNDJSONLine(line, alreadyEmittedText: alreadyEmitted)

            var newCID: String?
            var sawText = false
            for event in parsed.events {
                if case .externalSessionID(let cid) = event, !cid.isEmpty {
                    newCID = cid
                }
                if case .contentDelta(let d) = event, !d.isEmpty {
                    sawText = true
                }
            }

            if let newCID {
                stateLock.lock()
                _conversationID = newCID
                _lastActivityAt = Date()
                stateLock.unlock()
            }

            guard let continuation else { return }

            if sawText {
                stateLock.lock()
                _emittedTextInTurn = true
                _lastActivityAt = Date()
                stateLock.unlock()
            }

            for event in parsed.events {
                continuation.yield(event)
            }

            if let err = parsed.errorMessage {
                stateLock.lock()
                _activeContinuation = nil
                _isBusy = false
                _hasCompletedTurn = true
                _lastActivityAt = Date()
                stateLock.unlock()
                continuation.finish(throwing: AIError.providerMessage(err))
                return
            }

            if parsed.isResultEvent {
                stateLock.lock()
                let hadText = _emittedTextInTurn
                _activeContinuation = nil
                _isBusy = false
                _hasCompletedTurn = true
                _lastActivityAt = Date()
                stateLock.unlock()
                if !hadText {
                    continuation.finish(throwing: AIError.emptyResponse)
                } else {
                    continuation.finish()
                }
            }
        }
    }
}

/// `AIProviderProtocol` implementation backed by the local Antigravity CLI (`/opt/homebrew/bin/agy`).
/// Uses Vesper's lean Computer Use custom agent (`vesper-cu`) and a warm `--input-format stream-json`
/// worker pool to eliminate repeat cold-start latency and preserve `cua_repl` state across turns.
