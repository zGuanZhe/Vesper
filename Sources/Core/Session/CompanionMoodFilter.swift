import Foundation

/// Structured, restrained emotion states emitted optionally by the companion LLM
/// via leading `[mood:<name>]` tags and translated into smooth Live2D expression weights & micro-postures.
public enum CompanionMood: String, CaseIterable, Sendable, Codable, Equatable {
    case gentle
    case happy
    case blush
    case pout
    case star
    case curious
    case shadow
    case tears
    case sleepy

    /// Maps a semantic mood into the bundled Live2D expression name, if any.
    public var live2DExpressionName: String? {
        switch self {
        case .happy: return "happy"
        case .blush: return "blush"
        case .pout: return "pout"
        case .star: return "star_eye"
        case .shadow: return "shadow"
        case .tears: return "tears"
        case .gentle, .curious, .sleepy: return nil
        }
    }
}

public struct MoodFilterChunk: Sendable, Equatable {
    public let content: String
    public let moods: [CompanionMood]

    public init(content: String, moods: [CompanionMood] = []) {
        self.content = content
        self.moods = moods
    }
}

/// Streaming filter that silently strips `[mood:<name>]` tags even when split across arbitrary
/// SSE/NDJSON chunks, while passing ordinary markdown/code brackets untouched.
public struct CompanionMoodFilter: Sendable {
    private static let prefix = "[mood:"
    private static let maxPendingLength = 22

    private var pending: String = ""
    private var trimImmediateWhitespaceAfterTag: Bool = false
    private var hasEmittedVisibleContent: Bool = false

    public init() {}

    public mutating func push(_ chunk: String) -> MoodFilterChunk {
        guard !chunk.isEmpty else { return MoodFilterChunk(content: "") }
        let input = pending + chunk
        pending = ""

        var output = ""
        var moods: [CompanionMood] = []
        var idx = input.startIndex

        while idx < input.endIndex {
            if trimImmediateWhitespaceAfterTag {
                let ch = input[idx]
                if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                    idx = input.index(after: idx)
                    if ch == "\n" || ch == " " {
                        trimImmediateWhitespaceAfterTag = false
                    }
                    continue
                }
                trimImmediateWhitespaceAfterTag = false
            }

            if input[idx] == "[" {
                let remaining = input[idx...]

                // Case 1: Potential incomplete prefix (e.g. "[", "[mo", "[mood:")
                if remaining.count < Self.prefix.count {
                    if Self.prefix.hasPrefix(remaining.lowercased()) {
                        pending = String(remaining)
                        break
                    }
                    output.append("[")
                    hasEmittedVisibleContent = true
                    idx = input.index(after: idx)
                    continue
                }

                // Case 2: Matches "[mood:" prefix
                let headEnd = input.index(idx, offsetBy: Self.prefix.count)
                if input[idx..<headEnd].lowercased() == Self.prefix {
                    if let closeIdx = input[headEnd...].firstIndex(of: "]") {
                        let rawValue = input[headEnd..<closeIdx]
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased()
                        if let mood = CompanionMood(rawValue: rawValue) {
                            moods.append(mood)
                            idx = input.index(after: closeIdx)
                            if !hasEmittedVisibleContent {
                                trimImmediateWhitespaceAfterTag = true
                            }
                            continue
                        }
                        // Unknown mood value inside [mood:...]: strip cleanly only if short alpha token, else emit literally.
                        if rawValue.count <= 14 && rawValue.allSatisfy({ $0.isLetter || $0 == "_" }) {
                            idx = input.index(after: closeIdx)
                            if !hasEmittedVisibleContent {
                                trimImmediateWhitespaceAfterTag = true
                            }
                            continue
                        }
                    } else if remaining.count <= Self.maxPendingLength && !remaining.contains("\n") {
                        // Still streaming the rest of "[mood:blush]"
                        pending = String(remaining)
                        break
                    }
                }
            }

            let ch = input[idx]
            output.append(ch)
            if !ch.isWhitespace {
                hasEmittedVisibleContent = true
            }
            idx = input.index(after: idx)
        }

        return MoodFilterChunk(content: output, moods: moods)
    }

    public mutating func finish() -> MoodFilterChunk {
        guard !pending.isEmpty else { return MoodFilterChunk(content: "") }
        let tail = pending
        pending = ""
        return MoodFilterChunk(content: tail)
    }
}
