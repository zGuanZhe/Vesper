import Foundation

public protocol SessionStoreProtocol: Sendable {
    func save(_ session: ConversationSession) async
    func recent(limit: Int) async -> [ConversationSession]
    func latest() async -> ConversationSession?
    func delete(id: UUID) async
    func clear() async
}

public protocol SecretStoreProtocol: Sendable {
    func get(account: String) -> String?
    @discardableResult
    func set(_ value: String, account: String) -> Bool
    @discardableResult
    func delete(account: String) -> Bool
}
