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
        // Prefer macOS 26 structured Document recognition for natural paragraphs and tables.
        var docRequest = RecognizeDocumentsRequest()
        docRequest.textRecognitionOptions.automaticallyDetectLanguage = true
        docRequest.textRecognitionOptions.useLanguageCorrection = true

        if let docObservations = try? await docRequest.perform(on: image),
           let doc = docObservations.first?.document {
            let formatted = formatDocument(doc)
            if !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return formatted
            }
        }

        // Fallback to focused text recognition for single-line labels / sparse UI captures.
        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.automaticallyDetectsLanguage = true
        textRequest.usesLanguageCorrection = true
        let observations = try await textRequest.perform(on: image)
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func formatDocument(_ container: DocumentObservation.Container) -> String {
        var blocks: [(y: Double, text: String)] = []

        for paragraph in container.paragraphs {
            let text = paragraph.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            blocks.append((y: Double(paragraph.boundingRegion.boundingBox.cgRect.maxY), text: text))
        }

        for table in container.tables {
            var rows: [String] = []
            for row in table.rows {
                let cells = row.map { cell in
                    cell.content.text.transcript
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                rows.append(cells.joined(separator: "\t"))
            }
            let joined = rows.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append((y: Double(table.boundingRegion.boundingBox.cgRect.maxY), text: joined))
            }
        }

        if blocks.isEmpty {
            return container.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Sort top-to-bottom in normalized Vision coordinates (origin bottom-left).
        blocks.sort { $0.y > $1.y }
        return blocks.map(\.text).joined(separator: "\n\n")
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
