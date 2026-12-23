import AppKit
import WebKit

/// Transparent overlay view enabled ONLY while a whisper bubble is active, allowing a single
/// click on Hiyori to gently dismiss the whisper without passing a stray click underneath.
@MainActor
private final class CompanionTapDismissView: NSView {
    var onTap: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }
}

/// Borderless, transparent, click-through floating panel docked cleanly at the bottom-left
/// corner of the desktop. Temporarily captures a single click ONLY while a whisper bubble
/// is shown so tapping Hiyori dismisses the reminder cleanly.
@MainActor
final class CompanionPetPanel: NSPanel {
    let webView: WKWebView
    private let tapOverlay = CompanionTapDismissView(frame: .zero)

    var onTapCompanion: (() -> Void)? {
        didSet { tapOverlay.onTap = onTapCompanion }
    }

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

        tapOverlay.frame = NSRect(origin: .zero, size: contentRect.size)
        tapOverlay.autoresizingMask = [.width, .height]
        tapOverlay.isHidden = true
        container.addSubview(tapOverlay)

        contentView = container
    }

    func setTapToDismissActive(_ active: Bool) {
        tapOverlay.isHidden = !active
        ignoresMouseEvents = !active
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
