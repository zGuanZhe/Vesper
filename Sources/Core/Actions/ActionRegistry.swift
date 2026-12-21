import Foundation

/// Central registry for built-in and future user-defined card actions.
public struct ActionRegistry: Sendable {
    public private(set) var actions: [any CardActionProtocol]

    public init(actions: [any CardActionProtocol] = BuiltinActions.all) {
        self.actions = actions
    }

    public mutating func register(_ action: any CardActionProtocol) {
        if let idx = actions.firstIndex(where: { $0.id == action.id }) {
            actions[idx] = action
        } else {
            actions.append(action)
        }
    }

    public func availableActions(for snapshot: CardContextSnapshot) -> [any CardActionProtocol] {
        actions.filter { $0.isAvailable(for: snapshot) }
    }
}
