import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import VesperCore

@MainActor
final class ScreenOCRService {
    static let shared = ScreenOCRService()

    private var lastWarmUp: Date?
    private var warmUpInFlight = false
    private let warmUpMaxAge: TimeInterval = 10 * 60

    func warmUpIfStale() {
        guard !warmUpInFlight else { return }
        if let lastWarmUp, Date().timeIntervalSince(lastWarmUp) < warmUpMaxAge {
            return
        }
        guard let image = Self.makeWarmUpImage() else { return }
        warmUpInFlight = true
        Task.detached(priority: .utility) {
            let ok = (try? await Self.recognizeText(in: image)) != nil
            await MainActor.run {
                self.warmUpInFlight = false
                if ok { self.lastWarmUp = Date() }
            }
        }
    }

    func captureRegion() async throws -> (image: CGImage, pngData: Data?, releasePoint: CGPoint)? {
        let tempURL = makeTempURL(prefix: "vesper-ocr", ext: "png")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard try await Self.runScreenCapture(arguments: ["-i", "-x", "-t", "png", tempURL.path]),
              FileManager.default.fileExists(atPath: tempURL.path) else {
            return nil
        }

        let releasePoint = NSEvent.mouseLocation
        let loaded = await Task.detached(priority: .userInitiated) { () -> (CGImage, Data?)? in
            guard let data = try? Data(contentsOf: tempURL),
                  let image = Self.decodeOwnedBitmap(from: data) else {
                return nil
            }
            return (image, data)
        }.value

        guard let (image, pngData) = loaded else { return nil }
        return (image, pngData, releasePoint)
    }

    func captureFullScreen(on targetScreen: NSScreen? = nil) async throws -> ImageAttachment? {
        let tempURL = makeTempURL(prefix: "vesper-screen", ext: "jpg")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        let args: [String]
        if let screen, let rectArg = Self.cgCaptureRectArgument(for: screen.frame) {
            args = ["-x", "-R", rectArg.spec, "-t", "jpg", tempURL.path]
        } else {
            args = ["-x", "-m", "-t", "jpg", tempURL.path]
        }

        return try await captureVisionAttachment(arguments: args, tempURL: tempURL, label: "全屏截图", quality: 0.82)
    }

    /// Captures a specific screen-coordinate rectangle (AppKit global screen coords, origin bottom-left)
    /// compositing all visible windows inside the region — used by Screen Canvas "Ask Hiyori".
    func captureScreenRect(_ rect: NSRect, label: String = "屏上圈画") async throws -> ImageAttachment? {
        guard rect.width >= 16, rect.height >= 16,
              let rectArg = Self.cgCaptureRectArgument(for: rect) else {
            return nil
        }
        let tempURL = makeTempURL(prefix: "vesper-canvas", ext: "jpg")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let args = ["-x", "-R", rectArg.spec, "-t", "jpg", tempURL.path]
        return try await captureVisionAttachment(arguments: args, tempURL: tempURL, label: label, quality: 0.85)
    }

    /// Captures a lossless Retina PNG of an AppKit screen-coordinate rectangle (origin bottom-left),
    /// compositing both underlying apps and visible canvas ink.
    func captureLosslessPNG(rect: NSRect) async throws -> (image: NSImage, pngData: Data)? {
        guard rect.width >= 16, rect.height >= 16,
              let rectArg = Self.cgCaptureRectArgument(for: rect) else {
            return nil
        }
        let tempURL = makeTempURL(prefix: "vesper-snip", ext: "png")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard try await Self.runScreenCapture(arguments: ["-x", "-R", rectArg.spec, "-t", "png", tempURL.path]),
              FileManager.default.fileExists(atPath: tempURL.path),
              let data = try? Data(contentsOf: tempURL),
              let img = NSImage(data: data) else {
            return nil
        }
        img.size = NSSize(width: CGFloat(rectArg.width), height: CGFloat(rectArg.height))
        return (img, data)
    }

    /// Saves a lossless Retina PNG snapshot of the given screen (or rect) into the configured
    /// directory (falling back to macOS screenshot directory / `~/Desktop`) and copies to clipboard.
    func saveAnnotatedSnapshot(
        rect: NSRect,
        customDirectory: String = "",
        filePrefix: String = "Vesper涂鸦"
    ) async throws -> URL? {
        guard let result = try await captureLosslessPNG(rect: rect) else { return nil }

        let targetDir = Self.effectiveScreenshotDirectory(customDirectory: customDirectory)
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = "\(filePrefix)_\(formatter.string(from: Date()))"
        var destURL = targetDir.appendingPathComponent("\(baseName).png")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destURL.path) {
            destURL = targetDir.appendingPathComponent("\(baseName)_\(suffix).png")
            suffix += 1
        }

        try result.pngData.write(to: destURL, options: .atomic)

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(result.pngData, forType: .png)
        return destURL
    }

    static func effectiveScreenshotDirectory(customDirectory: String = "") -> URL {
        let trimmed = customDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let expanded = (custom as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    nonisolated static func recognizeText(from imageData: Data) async throws -> String {
        guard let image = decodeOwnedBitmap(from: imageData) else { return "" }
        return try await recognizeText(in: image)
    }

    nonisolated static func recognizeText(in image: CGImage) async throws -> String {
        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.recognitionLanguages = [
            Locale.Language(identifier: "zh-Hans"),
            Locale.Language(identifier: "en-US")
        ]
        textRequest.automaticallyDetectsLanguage = true
        // Disable aggressive autocorrection so code identifiers, file paths, and symbols stay verbatim.
        textRequest.usesLanguageCorrection = false

        let observations = try await textRequest.perform(on: image)
        return joinLines(observations)
    }

    // MARK: - Shared ScreenCapture Helpers

    private func makeTempURL(prefix: String, ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString).\(ext)")
    }

    private func captureVisionAttachment(
        arguments: [String],
        tempURL: URL,
        label: String,
        quality: Double
    ) async throws -> ImageAttachment? {
        guard try await Self.runScreenCapture(arguments: arguments),
              FileManager.default.fileExists(atPath: tempURL.path) else {
            return nil
        }

        return await Task.detached(priority: .userInitiated) { () -> ImageAttachment? in
            guard let rawData = try? Data(contentsOf: tempURL),
                  let image = Self.decodeOwnedBitmap(from: rawData),
                  let compressed = Self.compressForVision(image: image, maxLongEdge: 1600, quality: quality) else {
                return nil
            }
            return ImageAttachment(
                data: compressed.data,
                mimeType: "image/jpeg",
                pixelWidth: compressed.width,
                pixelHeight: compressed.height,
                label: label
            )
        }.value
    }

    private static func cgCaptureRectArgument(for rect: NSRect) -> (spec: String, width: Int, height: Int)? {
        guard let primaryMaxY = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? NSScreen.screens.first?.frame.maxY else {
            return nil
        }
        let cgX = Int(rect.origin.x.rounded())
        let cgY = Int((primaryMaxY - rect.maxY).rounded())
        let cgW = max(16, Int(rect.width.rounded()))
        let cgH = max(16, Int(rect.height.rounded()))
        return ("\(cgX),\(cgY),\(cgW),\(cgH)", cgW, cgH)
    }

    private static func runScreenCapture(arguments: [String]) async throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments

        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        return status == 0
    }

    // MARK: - Vision Bitmap & Line-Joining Utilities

    private nonisolated static func compressForVision(
        image: CGImage,
        maxLongEdge: Int,
        quality: Double
    ) -> (data: Data, width: Int, height: Int)? {
        let srcW = image.width
        let srcH = image.height
        guard srcW > 0, srcH > 0 else { return nil }

        let longEdge = max(srcW, srcH)
        let targetW: Int
        let targetH: Int
        let targetImage: CGImage

        if longEdge > maxLongEdge {
            let scale = Double(maxLongEdge) / Double(longEdge)
            targetW = max(1, Int((Double(srcW) * scale).rounded()))
            targetH = max(1, Int((Double(srcH) * scale).rounded()))
            guard let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            guard let resized = ctx.makeImage() else { return nil }
            targetImage = resized
        } else {
            targetW = srcW
            targetH = srcH
            targetImage = image
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, targetImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (mutableData as Data, targetW, targetH)
    }

    private nonisolated static func joinLines(_ observations: [RecognizedTextObservation]) -> String {
        struct LineBox {
            let text: String
            let rect: CGRect
        }

        let items: [LineBox] = observations.compactMap { obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return LineBox(text: text, rect: obs.boundingBox.cgRect)
        }
        guard !items.isEmpty else { return "" }

        let sorted = items.sorted { lhs, rhs in
            let midDiff = lhs.rect.midY - rhs.rect.midY
            let lineHeight = max(min(lhs.rect.height, rhs.rect.height), 0.008)
            if abs(midDiff) <= lineHeight * 0.48 {
                return lhs.rect.minX < rhs.rect.minX
            }
            return lhs.rect.midY > rhs.rect.midY
        }

        var rows: [[LineBox]] = []
        for item in sorted {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let lineHeight = max(min(anchor.rect.height, item.rect.height), 0.008)
                if abs(anchor.rect.midY - item.rect.midY) <= lineHeight * 0.48 {
                    rows[rows.count - 1].append(item)
                    continue
                }
            }
            rows.append([item])
        }

        let heights = items.map { $0.rect.height }.sorted()
        let medianHeight = heights[heights.count / 2]
        var output = ""

        for (index, row) in rows.enumerated() {
            let ordered = row.sorted { $0.rect.minX < $1.rect.minX }
            let lineText = ordered.map(\.text).joined(separator: " ")
            if index == 0 {
                output = lineText
            } else {
                let prevBottom = rows[index - 1].map { $0.rect.minY }.min() ?? 0
                let currTop = ordered.map { $0.rect.maxY }.max() ?? 0
                let gap = prevBottom - currTop
                let separator = gap > max(medianHeight * 0.85, 0.018) ? "\n\n" : "\n"
                output.append(separator)
                output.append(lineText)
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func decodeOwnedBitmap(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        guard let ctx = CGContext(
            data: nil,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return ctx.makeImage()
    }

    private nonisolated static func makeWarmUpImage() -> CGImage? {
        let width = 480
        let height = 96
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 36, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Vesper OCR warm up", attributes: attrs))
        ctx.textPosition = CGPoint(x: 16, y: 32)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}
