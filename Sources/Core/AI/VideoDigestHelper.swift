import Foundation

public enum VideoPlatform: String, Sendable, Equatable {
    case bilibili
    case youtube
    case web
}

public struct ParsedVideoURL: Sendable, Equatable {
    public let url: String
    public let platform: VideoPlatform
    public let videoID: String?

    public init(url: String, platform: VideoPlatform, videoID: String? = nil) {
        self.url = url
        self.platform = platform
        self.videoID = videoID
    }
}

public struct DetectedVideoTranscript: Sendable, Equatable {
    public let title: String?
    public let author: String?
    public let url: String?
    public let body: String
    public let timestampLineCount: Int

    public init(
        title: String? = nil,
        author: String? = nil,
        url: String? = nil,
        body: String,
        timestampLineCount: Int
    ) {
        self.title = title
        self.author = author
        self.url = url
        self.body = body
        self.timestampLineCount = timestampLineCount
    }
}

/// Pure parsing & formatting utilities for MoonDigest transcripts, Bilibili/YouTube links,
/// clickable timestamp jump URLs, and natural-language frame-inspection requests.
public enum VideoDigestHelper {
    public static let maxTranscriptCharacters = 22_000

    /// Extracts the first supported Bilibili or YouTube video URL from arbitrary text.
    public static func extractVideoURL(from text: String) -> ParsedVideoURL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pattern = #"https?://[^\s<>\]\)"'）】，。；]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for match in regex.matches(in: trimmed, range: nsRange) {
            guard let range = Range(match.range, in: trimmed) else { continue }
            let raw = String(trimmed[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}>\"'"))
            if let parsed = classifyVideoURL(raw) {
                return parsed
            }
        }
        return nil
    }

    public static func classifyVideoURL(_ rawURL: String) -> ParsedVideoURL? {
        guard var components = URLComponents(string: rawURL),
              let host = components.host?.lowercased() else {
            return nil
        }
        let path = components.path

        if host.contains("bilibili.com") {
            // Strip Bilibili locale prefixes (e.g. /zh-Hans/video/BV... -> /video/BV...)
            // because MoonDigest's URL validator expects canonical /video/, /bangumi/play/, /list/, /festival/ paths.
            var normalizedPath = path
            for localePrefix in ["/zh-Hans/", "/zh-Hant/", "/en/", "/ja/"] {
                if normalizedPath.lowercased().hasPrefix(localePrefix.lowercased()) {
                    normalizedPath = "/" + normalizedPath.dropFirst(localePrefix.count)
                    break
                }
            }
            if normalizedPath.contains("/video/") || normalizedPath.contains("/bangumi/play/") || normalizedPath.contains("/list/") || normalizedPath.contains("/festival/") {
                components.path = normalizedPath
                if let items = components.queryItems {
                    let keep = items.filter { ["p", "t", "bvid", "aid"].contains($0.name.lowercased()) }
                    components.queryItems = keep.isEmpty ? nil : keep
                }
                let canonical = components.url?.absoluteString ?? rawURL
                let bvid = extractBVID(from: normalizedPath)
                return ParsedVideoURL(url: canonical, platform: .bilibili, videoID: bvid)
            }
            return nil
        }
        if host == "b23.tv" {
            return ParsedVideoURL(url: rawURL, platform: .bilibili, videoID: nil)
        }
        if host.contains("youtube.com") {
            if path == "/watch",
               let vid = components.queryItems?.first(where: { $0.name == "v" })?.value,
               !vid.isEmpty {
                return ParsedVideoURL(url: rawURL, platform: .youtube, videoID: vid)
            }
            if path.hasPrefix("/shorts/") {
                let vid = path.replacingOccurrences(of: "/shorts/", with: "").split(separator: "/").first.map(String.init)
                return ParsedVideoURL(url: rawURL, platform: .youtube, videoID: vid)
            }
            return nil
        }
        if host == "youtu.be" {
            let vid = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "/").first.map(String.init)
            guard let vid, !vid.isEmpty else { return nil }
            return ParsedVideoURL(url: rawURL, platform: .youtube, videoID: vid)
        }
        return nil
    }

    /// Recognizes MoonDigest exported Markdown, copied subtitles, or raw SRT / timestamped transcripts.
    public static func detectMoonDigestTranscript(in rawText: String) -> DetectedVideoTranscript? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 80 else { return nil }

        let lines = trimmed.components(separatedBy: .newlines)
        let tsRegex = try? NSRegularExpression(
            pattern: #"^\s*(?:\[\d{1,2}:\d{2}(?::\d{2})?\]|\d{1,2}:\d{2}(?::\d{2})?\s+\S|\d{2}:\d{2}:\d{2}[,\.]\d{3}\s*-->)"#
        )
        var tsCount = 0
        var title: String?
        var author: String?
        let extractedURL = extractVideoURL(from: trimmed)?.url

        for line in lines {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if let tsRegex {
                let r = NSRange(clean.startIndex..<clean.endIndex, in: clean)
                if tsRegex.firstMatch(in: clean, range: r) != nil {
                    tsCount += 1
                }
            }
            if title == nil {
                if clean.hasPrefix("# ") {
                    title = String(clean.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                } else if clean.lowercased().hasPrefix("title:") {
                    title = clean.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
            }
            if author == nil {
                let lower = clean.lowercased()
                if lower.hasPrefix("author:") || lower.hasPrefix("up:") || clean.hasPrefix("UP主:") || clean.hasPrefix("作者:") {
                    if let colon = clean.firstIndex(of: ":") {
                        author = clean[clean.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    }
                }
            }
        }

        let hasMoonDigestMarkers = trimmed.contains("MoonDigest")
            || trimmed.contains("## 字幕")
            || trimmed.contains("## Transcript")
            || trimmed.contains("Transcript:")
            || trimmed.contains("bvid:")
            || (extractedURL != nil && tsCount >= 3)

        guard tsCount >= 4 || (hasMoonDigestMarkers && trimmed.count >= 160) else {
            return nil
        }

        return DetectedVideoTranscript(
            title: title,
            author: author,
            url: extractedURL,
            body: clipTranscript(trimmed, maxCharacters: maxTranscriptCharacters),
            timestampLineCount: tsCount
        )
    }

    /// Formats a timestamp in seconds as `mm:ss` or `hh:mm:ss`.
    public static func formatClock(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    /// Builds a clickable Bilibili or YouTube URL jumping straight to `seconds`.
    public static func timestampURL(baseURL: String, seconds: Int) -> String? {
        guard let parsed = classifyVideoURL(baseURL),
              var components = URLComponents(string: parsed.url) else {
            return nil
        }
        let sec = max(0, seconds)
        var items = (components.queryItems ?? []).filter { $0.name != "t" }
        switch parsed.platform {
        case .bilibili:
            items.append(URLQueryItem(name: "t", value: "\(sec)"))
        case .youtube:
            items.append(URLQueryItem(name: "t", value: "\(sec)s"))
        case .web:
            return nil
        }
        components.queryItems = items
        return components.url?.absoluteString
    }

    /// Extracts an explicit moment timestamp when the user asks to inspect a video frame
    /// (e.g. "帮我看看 05:20 的画面", "1:02:15 那页 PPT 写了什么", "第 3 分 15 秒的图表").
    public static func extractFrameTimestampSeconds(from question: String) -> Int? {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let visualKeywords = ["画面", "截帧", "截图", "那页", "这页", "ppt", "幻灯片", "图表", "图里", "屏幕", "代码", "公式", "看一下", "看看", "frame"]
        let lower = trimmed.lowercased()
        guard visualKeywords.contains(where: { lower.contains($0) }) else {
            return nil
        }

        // Match hh:mm:ss or mm:ss
        if let regex = try? NSRegularExpression(pattern: #"(?<!\d)(\d{1,2}):(\d{2})(?::(\d{2}))?(?!\d)"#) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               let r1 = Range(match.range(at: 1), in: trimmed),
               let r2 = Range(match.range(at: 2), in: trimmed),
               let n1 = Int(trimmed[r1]),
               let n2 = Int(trimmed[r2]) {
                if match.range(at: 3).location != NSNotFound,
                   let r3 = Range(match.range(at: 3), in: trimmed),
                   let n3 = Int(trimmed[r3]) {
                    return n1 * 3600 + n2 * 60 + n3
                }
                return n1 * 60 + n2
            }
        }

        // Match Chinese "X分Y秒"
        if let regex = try? NSRegularExpression(pattern: #"(\d{1,3})\s*分(?:钟)?\s*(\d{1,2})?\s*秒?"#) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               let r1 = Range(match.range(at: 1), in: trimmed),
               let mins = Int(trimmed[r1]) {
                var secs = 0
                if match.range(at: 2).location != NSNotFound,
                   let r2 = Range(match.range(at: 2), in: trimmed),
                   let s = Int(trimmed[r2]) {
                    secs = s
                }
                return mins * 60 + secs
            }
        }

        return nil
    }

    /// Keeps long video transcripts within safe prompt bounds while preserving intro, middle, and ending.
    public static func clipTranscript(_ text: String, maxCharacters: Int = maxTranscriptCharacters) -> String {
        guard text.count > maxCharacters else { return text }
        let headLen = Int(Double(maxCharacters) * 0.65)
        let tailLen = maxCharacters - headLen - 40
        let head = text.prefix(headLen)
        let tail = text.suffix(max(0, tailLen))
        return "\(head)\n\n…（中间部分因长度限制略过）…\n\n\(tail)"
    }

    private static func extractBVID(from path: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"BV[0-9A-Za-z]{10}"#) else { return nil }
        let r = NSRange(path.startIndex..<path.endIndex, in: path)
        guard let m = regex.firstMatch(in: path, range: r),
              let range = Range(m.range, in: path) else { return nil }
        return String(path[range])
    }
}
