import Foundation

public actor InMemorySessionStore: SessionStoreProtocol {
    private let capacity: Int
    private var sessions: [ConversationSession] = []

    public init(capacity: Int = 10) {
        self.capacity = max(1, capacity)
    }

    public func save(_ session: ConversationSession) async {
        guard session.hasContent else { return }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions.remove(at: index)
        }
        sessions.insert(session, at: 0)
        if sessions.count > capacity {
            sessions.removeLast(sessions.count - capacity)
        }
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
    }

    public func clear() async {
        sessions.removeAll()
    }
}
