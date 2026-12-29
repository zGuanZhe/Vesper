import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit

/// Serves local Live2D runtime scripts, stage HTML, and unpacked Live2D model assets
/// offline to the companion WKWebView via `vesper-companion://` without opening any TCP port.
/// Oversized model texture atlases (>2048px, e.g. 4096x4096) are downscaled on-the-fly in memory
/// to 2048px (still ~2x supersampled on Retina at desktop companion scale) to slash WebKit RAM by ~70%
/// without mutating original files on disk.
final class CompanionSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "vesper-companion"
    private static let maxModelTextureDimension = 2048

    private let runtimeDirectory: URL
    private let accessoriesDirectory: URL
    private let outfitsDirectory: URL
    private let modelDirectoryProvider: @Sendable () -> URL

    init(
        runtimeDirectory: URL,
        accessoriesDirectory: URL,
        outfitsDirectory: URL,
        modelDirectoryProvider: @escaping @Sendable () -> URL
    ) {
        self.runtimeDirectory = runtimeDirectory
        self.accessoriesDirectory = accessoriesDirectory
        self.outfitsDirectory = outfitsDirectory
        self.modelDirectoryProvider = modelDirectoryProvider
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let host = url.host ?? ""
        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if host == "app", rawPath == "stage.html" {
            let html = Data(CompanionStageTemplate.stageHTML.utf8)
            respond(task: urlSchemeTask, url: url, data: html, mimeType: "text/html; charset=utf-8")
            return
        }

        let baseDir: URL
        switch host {
        case "runtime":
            baseDir = runtimeDirectory
        case "accessories":
            baseDir = accessoriesDirectory
        case "outfits":
            baseDir = outfitsDirectory
        case "model":
            baseDir = modelDirectoryProvider()
        default:
            respondNotFound(task: urlSchemeTask, url: url)
            return
        }

        guard let targetURL = safeResolve(base: baseDir, relativePath: rawPath),
              var data = try? Data(contentsOf: targetURL) else {
            respondNotFound(task: urlSchemeTask, url: url)
            return
        }

        let ext = targetURL.pathExtension.lowercased()
        if host == "model", (ext == "png" || ext == "jpg" || ext == "jpeg" || ext == "webp") {
            data = downscaledModelTextureIfNeeded(data: data, fileURL: targetURL)
        }

        respond(task: urlSchemeTask, url: url, data: data, mimeType: Self.mimeType(for: ext))
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Synchronous local reads complete immediately.
    }

    private func downscaledModelTextureIfNeeded(data: Data, fileURL: URL) -> Data {
        _ = fileURL
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              max(w, h) > Self.maxModelTextureDimension else {
            return data
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxModelTextureDimension,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return data
        }
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            return data
        }
        CGImageDestinationAddImage(dest, thumbnail, nil)
        guard CGImageDestinationFinalize(dest) else {
            return data
        }
        return mutable as Data
    }

    private func safeResolve(base: URL, relativePath: String) -> URL? {
        let decoded = relativePath.removingPercentEncoding ?? relativePath
        let candidate = base.appendingPathComponent(decoded).standardizedFileURL
        let baseStd = base.standardizedFileURL.path
        let candPath = candidate.path
        guard candPath == baseStd || candPath.hasPrefix(baseStd + "/") else {
            return nil
        }
        return candidate
    }

    private func respond(task: any WKURLSchemeTask, url: URL, data: Data, mimeType: String) {
        let headers: [String: String] = [
            "Content-Type": mimeType,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store"
        ]
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.cannotDecodeContentData))
        }
    }

    private func respondNotFound(task: any WKURLSchemeTask, url: URL) {
        let body = Data("Not Found".utf8)
        let headers: [String: String] = [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": "\(body.count)",
            "Access-Control-Allow-Origin": "*"
        ]
        if let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.fileDoesNotExist))
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "moc3", "bin": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }
}
