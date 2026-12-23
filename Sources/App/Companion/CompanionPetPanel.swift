import AppKit
import WebKit

/// Borderless, transparent, fully click-through floating panel docked cleanly at the bottom-left
/// corner of the desktop so it never intercepts clicks or blocks underlying UI.
@MainActor
final class CompanionPetPanel: NSPanel {
    let webView: WKWebView

    init(contentRect: NSRect, webConfiguration: WKWebViewConfiguration) {
        self.webView = WKWebView(frame: NSRect(origin: .zero, size: contentRect.size), configuration: webConfiguration)

        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Docked cleanly at true bottom-left corner without obstructing mouse clicks underneath.
        level = .statusBar
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = NSView(frame: NSRect(origin: .zero, size: contentRect.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.autoresizingMask = [.width, .height]

        webView.setValue(false, forKey: "drawsBackground")
        webView.autoresizingMask = [.width, .height]
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(webView)

        contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
