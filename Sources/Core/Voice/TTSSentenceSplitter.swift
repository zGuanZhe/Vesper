import Foundation

/// Streaming sentence boundary splitter for real-time TTS playback.
/// Strips Markdown syntax, skips fenced code blocks and bare URLs, and flushes natural
/// Chinese/English clauses promptly to keep first-audio latency low.
public struct TTSSentenceSplitter: Sendable {
    private var buffer: String = ""
    private var insideCodeFence: Bool = false
    private var backtickRun: Int = 0

    public init() {}

    public mutating func push(_ delta: String) -> [String] {
        guard !delta.isEmpty else { return [] }
        var emitted: [String] = []

        for ch in delta {
            if ch == "`" {
                backtickRun += 1
                if backtickRun == 3 {
                    insideCodeFence.toggle()
                    backtickRun = 0
                    if insideCodeFence {
                        if let flushed = flushCleanBuffer() {
                            emitted.append(flushed)
                        }
                    }
                }
                continue
            } else if backtickRun > 0 {
                // Single/double inline code backticks are stripped cleanly for natural speech.
                backtickRun = 0
            }

            if insideCodeFence {
                continue
            }

            buffer.append(ch)

            if Self.isStrongTerminator(ch) {
                if let sentence = flushCleanBuffer() {
                    emitted.append(sentence)
                }
            } else if Self.isSoftPause(ch) && buffer.count >= 34 {
                if let sentence = flushCleanBuffer() {
                    emitted.append(sentence)
                }
            } else if buffer.count >= 92 {
                if let sentence = flushCleanBuffer() {
                    emitted.append(sentence)
                }
            }
        }

        return emitted
    }

    public mutating func finish() -> [String] {
        backtickRun = 0
        if insideCodeFence {
            buffer = ""
            insideCodeFence = false
            return []
        }
        if let tail = flushCleanBuffer() {
            return [tail]
        }
        return []
    }

    private mutating func flushCleanBuffer() -> String? {
        let raw = buffer
        buffer = ""
        let cleaned = Self.sanitizeForSpeech(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func isStrongTerminator(_ ch: Character) -> Bool {
        ch == "。" || ch == "！" || ch == "？" || ch == "!" || ch == "?" || ch == "；" || ch == ";" || ch == "\n"
    }

    private static func isSoftPause(_ ch: Character) -> Bool {
        ch == "，" || ch == "," || ch == "、" || ch == "：" || ch == ":"
    }

    /// Cleans Markdown formatting, links, file URLs, and decorative symbols into natural spoken text.
    public static func sanitizeForSpeech(_ raw: String) -> String {
        var s = raw
        // Convert Markdown links `[label](url)` -> `label`.
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
        // Drop raw http/https/file URLs.
        s = s.replacingOccurrences(of: #"(https?|file)://\S+"#, with: "", options: .regularExpression)
        // Drop Markdown heading markers, emphasis asterisks, blockquotes, list bullets.
        s = s.replacingOccurrences(of: #"(?m)^\s*([#>\-\*]+|\d+\.)\s+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_~`|]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Ensure there is actual pronounceable letter/CJK/digit content.
        let hasSpeakable = s.unicodeScalars.contains { scalar in
            CharacterSet.alphanumerics.contains(scalar)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
        }
        return hasSpeakable ? s : ""
    }
}
