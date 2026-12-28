import Foundation
import VesperCore

// MARK: - Session Persistence, History CRUD, Export & Memory Distillation

extension CardSessionCoordinator {
    func loadSession(_ session: ConversationSession) {
        cancelStreamInternal()
        persistCurrentSession()
        sessionID = session.id
        sessionBackend = session.backend
        externalSessionID = session.externalSessionID
        sessionTitle = session.title
        isSessionPinned = session.isPinned
        branchMetadata = nil
        isInheritedHistoryExpanded = false
        context = session.context
        messages = session.messages
        isContextExpanded = session.messages.isEmpty
        subSelection = nil
        pendingImage = nil
        errorMessage = nil
        phase = session.messages.isEmpty ? (session.context == nil ? .ready : .contextAttached) : .conversing
        emitWindow(.focusComposer)
    }

    func togglePinSession(_ session: ConversationSession) {
        var updated = session
        updated.isPinned.toggle()
        if session.id == sessionID {
            isSessionPinned = updated.isPinned
        }
        Task { [sessionStore] in
            await sessionStore.save(updated)
            let list = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = list
            }
        }
    }

    func deleteSession(id: UUID) {
        if id == sessionID {
            cancelStreamInternal()
            emitCompanion(.streamingChanged(false))
            resetSessionState()
        }
        Task { [sessionStore] in
            await sessionStore.delete(id: id)
            let updated = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = updated
            }
        }
    }

    func clearUnpinnedSessions() {
        let toDelete = recentSessions.filter { !$0.isPinned }.map(\.id)
        if !isSessionPinned && toDelete.contains(sessionID) {
            cancelStreamInternal()
            emitCompanion(.streamingChanged(false))
            resetSessionState()
        }
        Task { [sessionStore] in
            for id in toDelete {
                await sessionStore.delete(id: id)
            }
            let updated = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = updated
            }
        }
    }

    func exportCurrentSessionMarkdown() {
        let current = makeSessionSnapshot()
        copyToPasteboard(current.exportAsMarkdown(assistantName: assistantDisplayName), feedbackKey: "header.export")
    }

    func copySessionMarkdown(_ session: ConversationSession) {
        let name = session.backend == .antigravity ? "Hiyori · AGY" : assistantDisplayName
        copyToPasteboard(session.exportAsMarkdown(assistantName: name), feedbackKey: "history.export.\(session.id.uuidString)")
    }

    func archiveCurrentSessionToObsidian() {
        archiveSessionToObsidian(makeSessionSnapshot(), feedbackKey: "header.archive")
    }

    func archiveSessionToObsidian(_ session: ConversationSession, feedbackKey: String? = nil) {
        let dir = settingsStore.settings.obsidianArchiveDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else {
            errorMessage = "请先在设置中填写 Obsidian 归档目录。"
            return
        }
        let name = session.backend == .antigravity ? "Hiyori · AGY" : assistantDisplayName
        do {
            _ = try ObsidianArchiver.archive(session: session, assistantName: name, directoryPath: dir)
            let key = feedbackKey ?? "history.archive.\(session.id.uuidString)"
            showTransientFeedback(key: key, durationMs: 1500)
        } catch {
            errorMessage = "归档到 Obsidian 失败：\(error.localizedDescription)"
        }
    }

    func makeSessionSnapshot() -> ConversationSession {
        ConversationSession(
            id: sessionID,
            context: context,
            messages: messages.map {
                var copy = $0
                copy.isStreaming = false
                return copy
            },
            updatedAt: Date(),
            title: sessionTitle,
            backend: sessionBackend,
            externalSessionID: externalSessionID,
            isPinned: isSessionPinned,
            modelID: activeModelDisplay
        )
    }

    func persistCurrentSession() {
        guard hasActiveContent else { return }
        guard settingsStore.settings.shouldPersistSession(for: sessionBackend, isPinned: isSessionPinned) else {
            return
        }
        let snapshot = makeSessionSnapshot()
        Task { [sessionStore] in
            await sessionStore.save(snapshot)
            let recent = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = recent
            }
        }
    }

    func refreshRecentSessions() {
        Task { [sessionStore] in
            let recent = await sessionStore.recent(limit: 30)
            await MainActor.run {
                self.recentSessions = recent
            }
        }
    }

    /// Quietly distills memorable personal facts or shared moments from Fast Gateway
    /// conversations and persists them into `agy-soul` via its single-writer `memory-cli.mjs`.
    func distillMemoryToAgySoulIfNeeded() {
        let cfg = settingsStore.settings
        guard cfg.companionPersonaEnabled,
              cfg.syncAgySoulCard,
              cfg.companionMemoryEnabled,
              sessionBackend == .openAICompatible,
              AgySoulBridge.isMemoryCLIAvailable(),
              let soul = AgySoulBridge.loadSnapshot(),
              let transcript = AgySoulBridge.buildTranscript(from: messages) else {
            return
        }

        let signature = "\(sessionID.uuidString)#\(messages.count)"
        guard signature != lastDistilledSessionSignature else { return }
        lastDistilledSessionSignature = signature

        let provider = settingsStore.makeProvider()
        let model = cfg.effectiveModel(forVision: false)
        let charID = soul.characterID
        let userID = soul.userID

        Task.detached(priority: .utility) {
            let req = ChatRequest(
                model: model,
                systemPrompt: AgySoulBridge.distillationSystemPrompt,
                messages: [ConversationMessage(role: .user, displayText: transcript)]
            )
            var responseText = ""
            do {
                for try await event in provider.stream(request: req) {
                    if case .contentDelta(let d) = event {
                        responseText.append(contentsOf: d)
                    }
                }
            } catch {
                return
            }
            let distilled = AgySoulBridge.parseDistilledJSON(responseText)
            if !distilled.isEmpty {
                AgySoulBridge.persistViaCLI(distilled, characterID: charID, userID: userID)
            }
        }
    }
}
