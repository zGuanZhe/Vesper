import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Vision

struct OCRCaptureResult: Sendable {
    let text: String
    let imageData: Data?
    let releasePoint: CGPoint
}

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
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-t", "png", tempURL.path]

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

        guard status == 0 else {
            return nil
        }
        guard FileManager.default.fileExists(atPath: tempURL.path) else {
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

        // Sort top-to-bottom (Vision origin is bottom-left), then left-to-right.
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
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Glint OCR warm up", attributes: attrs))
        ctx.textPosition = CGPoint(x: 16, y: 32)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}
