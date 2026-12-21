import Foundation

/// Separates inline `<think>...</think>` blocks from visible assistant Markdown across arbitrary SSE chunk boundaries.
public struct ReasoningStreamFilter: Sendable {
    private static let openTag = "<think>"
    private static let closeTag = "</think>"

    private var buffer: String = ""
    private var insideThinkBlock: Bool = false

    public init() {}

    public mutating func pushContent(_ delta: String) -> (reasoning: String, content: String) {
        guard !delta.isEmpty else { return ("", "") }
        buffer.append(delta)

        var reasoningOut = ""
        var contentOut = ""

        while !buffer.isEmpty {
            if insideThinkBlock {
                if let range = buffer.range(of: Self.closeTag, options: .caseInsensitive) {
                    reasoningOut.append(contentsOf: buffer[..<range.lowerBound])
                    buffer.removeSubrange(..<range.upperBound)
                    insideThinkBlock = false
                } else {
                    let safeCount = safePrefixLength(in: buffer, potentialTag: Self.closeTag)
                    if safeCount > 0 {
                        let splitIndex = buffer.index(buffer.startIndex, offsetBy: safeCount)
                        reasoningOut.append(contentsOf: buffer[..<splitIndex])
                        buffer.removeSubrange(..<splitIndex)
                    }
                    break
                }
            } else {
                if let range = buffer.range(of: Self.openTag, options: .caseInsensitive) {
                    contentOut.append(contentsOf: buffer[..<range.lowerBound])
                    buffer.removeSubrange(..<range.upperBound)
                    insideThinkBlock = true
                } else {
                    let safeCount = safePrefixLength(in: buffer, potentialTag: Self.openTag)
                    if safeCount > 0 {
                        let splitIndex = buffer.index(buffer.startIndex, offsetBy: safeCount)
                        contentOut.append(contentsOf: buffer[..<splitIndex])
                        buffer.removeSubrange(..<splitIndex)
                    }
                    break
                }
            }
        }

        return (reasoningOut, contentOut)
    }

    public mutating func finish() -> (reasoning: String, content: String) {
        defer {
            buffer = ""
            insideThinkBlock = false
        }
        guard !buffer.isEmpty else { return ("", "") }
        if insideThinkBlock {
            return (buffer, "")
        }
        return ("", buffer)
    }

    private func safePrefixLength(in text: String, potentialTag: String) -> Int {
        let lowerText = text.lowercased()
        let lowerTag = potentialTag.lowercased()
        let maxCheck = min(lowerText.count, lowerTag.count - 1)
        if maxCheck <= 0 { return text.count }

        for suffixLen in stride(from: maxCheck, through: 1, by: -1) {
            let suffix = lowerText.suffix(suffixLen)
            if lowerTag.hasPrefix(suffix) {
                return text.count - suffixLen
            }
        }
        return text.count
    }
}
