import Foundation

/// Persists recent conversation sessions atomically to a local JSON file (`0600`)
/// so chat history survives restarts while stripping heavy inline image binaries on disk.
public actor LocalFileSessionStore: SessionStoreProtocol {
    private let fileURL: URL
    private let capacity: Int
    private var sessions: [ConversationSession]

    public init(fileURL: URL? = nil, capacity: Int = 30) {
        self.capacity = max(1, capacity)
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport.appendingPathComponent("Vesper/sessions.json")
        }
        self.sessions = Self.loadFromDisk(url: self.fileURL)
    }

    public func save(_ session: ConversationSession) async {
        guard session.hasContent else { return }
        let lightweight = Self.stripHeavyBinaryPayloads(session)
        if let index = sessions.firstIndex(where: { $0.id == lightweight.id }) {
            sessions.remove(at: index)
        }
        sessions.insert(lightweight, at: 0)
        sortSessions()
        if sessions.count > capacity {
            // Evict oldest unpinned sessions first so pinned conversations are never dropped.
            while sessions.count > capacity {
                if let lastUnpinned = sessions.lastIndex(where: { !$0.isPinned }) {
                    sessions.remove(at: lastUnpinned)
                } else {
                    sessions.removeLast()
                }
            }
        }
        persistToDisk()
    }

    public func recent(limit: Int) async -> [ConversationSession] {
        guard limit > 0 else { return [] }
        return Array(sessions.prefix(limit))
    }

    public func latest() async -> ConversationSession? {
        sessions.first
    }

    public func delete(id: UUID) async {
        sessions.removeAll { $0.id == id }
        persistToDisk()
    }

    public func clear() async {
        sessions.removeAll()
        persistToDisk()
    }

    // MARK: - Disk I/O

    private func sortSessions() {
        sessions.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private static func loadFromDisk(url: URL) -> [ConversationSession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ConversationSession].self, from: data)) ?? []
    }

    private func persistToDisk() {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sessions) else { return }
        try? data.write(to: fileURL, options: Data.WritingOptions.atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func stripHeavyBinaryPayloads(_ session: ConversationSession) -> ConversationSession {
        let cleanContext = session.context.map { ctx in
            CapturedContext(
                id: ctx.id,
                origin: ctx.origin,
                text: ctx.text,
                imageData: nil,
                imageMIMEType: nil,
                sourceApp: ctx.sourceApp,
                createdAt: ctx.createdAt
            )
        }
        let cleanMessages = session.messages.map { msg in
            let textOnlyParts = msg.parts.compactMap { part -> ContentPart? in
                switch part {
                case .text(let s): return .text(s)
                case .quotedSnippet(let t, let s): return .quotedSnippet(text: t, surrounding: s)
                case .image: return nil
                }
            }
            return ConversationMessage(
                id: msg.id,
                role: msg.role,
                displayText: msg.displayText,
                parts: textOnlyParts.isEmpty ? [.text(msg.displayText)] : textOnlyParts,
                reasoning: msg.reasoning,
                actionTag: msg.actionTag,
                attachedQuote: msg.attachedQuote,
                usage: msg.usage,
                isStreaming: false,
                errorMessage: msg.errorMessage,
                createdAt: msg.createdAt
            )
        }
        return ConversationSession(
            id: session.id,
            context: cleanContext,
            messages: cleanMessages,
            createdAt: session.createdAt,
            updatedAt: session.updatedAt,
            title: session.title,
            backend: session.backend,
            externalSessionID: session.externalSessionID,
            isPinned: session.isPinned,
            modelID: session.modelID
        )
    }
}
