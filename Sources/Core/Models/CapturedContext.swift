import Foundation

public enum ContextOrigin: String, Sendable, Codable, Equatable {
    case selection
    case screenOCR
    case clipboard
    case screenImage
    case videoTranscript
    case external
}

public struct SourceAppInfo: Sendable, Codable, Equatable {
    public let bundleIdentifier: String?
    public let localizedName: String?
    public let processIdentifier: Int32?

    public init(
        bundleIdentifier: String? = nil,
        localizedName: String? = nil,
        processIdentifier: Int32? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.processIdentifier = processIdentifier
    }

    public var displayName: String? {
        if let localizedName, !localizedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return localizedName
        }
        return nil
    }
}

public struct CapturedContext: Sendable, Identifiable, Codable, Equatable {
    public let id: UUID
    public let origin: ContextOrigin
    public var text: String?
    public var imageData: Data?
    public var imageMIMEType: String?
    public var sourceApp: SourceAppInfo?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        origin: ContextOrigin,
        text: String? = nil,
        imageData: Data? = nil,
        imageMIMEType: String? = nil,
        sourceApp: SourceAppInfo? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.origin = origin
        self.text = text
        self.imageData = imageData
        self.imageMIMEType = imageMIMEType
        self.sourceApp = sourceApp
        self.createdAt = createdAt
    }

    public var badgeLabel: String {
        switch origin {
        case .selection:
            if let name = sourceApp?.displayName {
                return "划词 · \(name)"
            }
            return "划词文本"
        case .screenOCR:
            return "截图文字"
        case .clipboard:
            return "剪贴板"
        case .screenImage:
            return "截图画面"
        case .videoTranscript:
            if let name = sourceApp?.displayName {
                return "视频 · \(name)"
            }
            return "视频字幕"
        case .external:
            if let name = sourceApp?.displayName {
                return name
            }
            return "外部上下文"
        }
    }

    public var badgeSystemImage: String {
        switch origin {
        case .selection: return "text.cursor"
        case .screenOCR: return "text.viewfinder"
        case .clipboard: return "doc.on.clipboard"
        case .screenImage: return "photo"
        case .videoTranscript: return "play.rectangle"
        case .external: return "tray.and.arrow.down"
        }
    }

    public var trimmedText: String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var hasText: Bool {
        !trimmedText.isEmpty
    }

    public var hasImage: Bool {
        imageData != nil && !(imageData?.isEmpty ?? true)
    }
}

public struct ImageAttachment: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let data: Data
    public let mimeType: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let label: String

    public init(
        id: UUID = UUID(),
        data: Data,
        mimeType: String = "image/jpeg",
        pixelWidth: Int,
        pixelHeight: Int,
        label: String = "全屏截图"
    ) {
        self.id = id
        self.data = data
        self.mimeType = mimeType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.label = label
    }

    public var resolutionText: String {
        "\(pixelWidth)×\(pixelHeight)"
    }
}

public struct SubSelection: Sendable, Identifiable, Equatable {
    public enum Origin: String, Sendable, Equatable {
        case answer
        case context
        case externalApp
    }

    public let id: UUID
    public let text: String
    public let surroundingText: String?
    public let origin: Origin

    public init(
        id: UUID = UUID(),
        text: String,
        surroundingText: String? = nil,
        origin: Origin
    ) {
        self.id = id
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.surroundingText = surroundingText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.origin = origin
    }
}
