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

/// Converts streaming assistant prose deltas into a compact sequence of natural A/I/U/E/O
/// viseme & breath-pause tokens (`a`, `e`, `i`, `o`, `u`, `p`, `P`) while skipping code blocks,
/// inline code, LaTeX formulas, and Markdown markup so Live2D lip-sync tracks real spoken phrases
/// at a calm, unhurried pace.
public struct CompanionSpeechVisemeParser: Sendable {
    private static let oChars: Set<Character> = Set("哦喔啰么多我过错好到走说做老早高报落坐火波破摸佛莫诺若所作")
    private static let uChars: Set<Character> = Set("呜不书出如都路住度复无五主物数图读独入初苦呼湖步部普木目足组")
    private static let iChars: Set<Character> = Set("一你以里几七起力理体比其机气系意西息细洗喜低地底提题米密你季记计级极")
    private static let eChars: Set<Character> = Set("的了这可和个特设则得折车扯热社色乐客刻格哥额恶")
    private static let aChars: Set<Character> = Set("啊吧啦呀哪他她那大下把法加差拉怕爬马妈打答拿哈花话画化发")
    private static let fallbackPool: [Character] = ["a", "e", "i", "o", "a", "e", "u", "i"]

    private var inCodeFence = false
    private var inInlineCode = false
    private var inDollarMath = false
    private var backtickRun = 0
    private var inEnglishVowelRun = false
    private var lastEmitted: Character = "P"
    private var lastVowel: Character = "e"

    public init() {}

    public mutating func reset() {
        inCodeFence = false
        inInlineCode = false
        inDollarMath = false
        backtickRun = 0
        inEnglishVowelRun = false
        lastEmitted = "P"
        lastVowel = "e"
    }

    public mutating func push(_ delta: String) -> String {
        guard !delta.isEmpty else { return "" }
        var out = ""
        out.reserveCapacity(min(delta.count, 32))

        for ch in delta {
            // Track backtick runs (` vs ```).
            if ch == "`" {
                backtickRun += 1
                if backtickRun == 3 {
                    inCodeFence.toggle()
                    inInlineCode = false
                    backtickRun = 0
                }
                inEnglishVowelRun = false
                continue
            } else if backtickRun > 0 {
                if !inCodeFence && backtickRun == 1 {
                    inInlineCode.toggle()
                }
                backtickRun = 0
            }

            if inCodeFence || inInlineCode {
                inEnglishVowelRun = false
                continue
            }

            // Skip LaTeX math spans (`$...$` / `$$...$$`).
            if ch == "$" {
                inDollarMath.toggle()
                inEnglishVowelRun = false
                continue
            }
            if inDollarMath {
                if ch == "\n" {
                    inDollarMath = false
                }
                continue
            }

            // Sentence-level breath pause.
            if ch == "。" || ch == "！" || ch == "？" || ch == "!" || ch == "?" || ch == "…" || ch == "\n" {
                inEnglishVowelRun = false
                if lastEmitted != "P" {
                    out.append("P")
                    lastEmitted = "P"
                }
                continue
            }

            // Short clause pause.
            if ch == "，" || ch == "、" || ch == "；" || ch == "：" || ch == "," || ch == ";" || ch == ":" || ch == "～" || ch == "~" {
                inEnglishVowelRun = false
                if lastEmitted != "p" && lastEmitted != "P" {
                    out.append("p")
                    lastEmitted = "p"
                }
                continue
            }

            // Chinese / CJK syllable -> 1 natural vowel viseme.
            if Self.isCJK(ch) {
                inEnglishVowelRun = false
                let v = pickChineseViseme(for: ch)
                out.append(v)
                lastEmitted = v
                lastVowel = v
                continue
            }

            // English / Latin words -> emit viseme on vowel cluster onset so consonants don't chatter.
            if ch.isASCII && ch.isLetter {
                let lower = ch.lowercased().first ?? ch
                let vowel: Character?
                switch lower {
                case "a": vowel = "a"
                case "e": vowel = "e"
                case "i", "y": vowel = "i"
                case "o": vowel = "o"
                case "u", "w": vowel = "u"
                default: vowel = nil
                }
                if let v = vowel {
                    if !inEnglishVowelRun {
                        out.append(v)
                        lastEmitted = v
                        lastVowel = v
                        inEnglishVowelRun = true
                    }
                } else {
                    inEnglishVowelRun = false
                }
                continue
            }

            // Whitespace / Markdown punctuation resets vowel run without flapping.
            inEnglishVowelRun = false
        }

        return out
    }

    private func pickChineseViseme(for ch: Character) -> Character {
        if Self.oChars.contains(ch) { return "o" }
        if Self.uChars.contains(ch) { return "u" }
        if Self.iChars.contains(ch) { return "i" }
        if Self.eChars.contains(ch) { return "e" }
        if Self.aChars.contains(ch) { return "a" }

        let scalar = Int(ch.unicodeScalars.first?.value ?? 0)
        var pick = Self.fallbackPool[scalar % Self.fallbackPool.count]
        if pick == lastVowel {
            pick = Self.fallbackPool[(scalar + 1) % Self.fallbackPool.count]
        }
        return pick
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }
}
