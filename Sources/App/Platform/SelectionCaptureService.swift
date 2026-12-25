import AppKit
import ApplicationServices
import Foundation
import os
import VesperCore
import OpenSelection

@MainActor
final class SelectionCaptureService: ContextSourceProtocol {
    let origin: ContextOrigin = .selection

    private nonisolated static let logger = Logger(subsystem: "com.guan.Vesper", category: "selection")

    var isEnabled: () -> Bool = { true }

    private var monitor: OpenSelectionMonitor?
    private var isRunning = false

    func start(onCapture: @escaping @MainActor (CapturedContext) -> Void) {
        if monitor == nil {
            var excluded: Set<String> = []
            if let ownID = Bundle.main.bundleIdentifier {
                excluded.insert(ownID)
            }
            let mon = OpenSelectionMonitor(
                configuration: .default,
                excludedBundleIDs: excluded
            )
            // Global event monitors never deliver events targeting our own windows.
            // Do NOT gate on `panel.isKeyWindow`: a `.nonactivatingPanel` opened via hotkey
            // can stay key while the user drags text inside another app, which silently broke capture.
            mon.isSuppressed = { [weak self] in
                guard let self else { return true }
                return !self.isEnabled()
            }
            mon.onSelection = { result in
                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let source = SourceAppInfo(
                    bundleIdentifier: result.sourceApp?.bundleIdentifier,
                    localizedName: result.sourceApp?.localizedName,
                    processIdentifier: result.sourceApp?.processIdentifier
                )
                Self.logger.info("captured external selection len=\(trimmed.count, privacy: .public) app=\(source.localizedName ?? "unknown", privacy: .public)")
                let context = CapturedContext(
                    origin: .selection,
                    text: trimmed,
                    sourceApp: source
                )
                Task { @MainActor in
                    onCapture(context)
                }
            }
            self.monitor = mon
        }
        guard !isRunning else { return }
        monitor?.start()
        isRunning = true
    }

    /// Reads the currently selected text from `app` on demand (e.g. immediately when ⌥A is pressed,
    /// before Vesper activates its panel). Uses OpenSelection's AX-first read with evidence-gated
    /// clipboard copy fallback so empty selections never trigger bogus copies or alter the pasteboard.
    func captureCurrentSelection(from app: NSRunningApplication?) async -> CapturedContext? {
        guard let app else { return nil }
        if let ownID = Bundle.main.bundleIdentifier, app.bundleIdentifier == ownID {
            return nil
        }
        guard AXIsProcessTrusted() else {
            Self.logger.notice("hotkey selection skipped: AXIsProcessTrusted=false")
            return nil
        }

        let start = CFAbsoluteTimeGetCurrent()
        let result = await OpenSelection.retrieve(
            for: app,
            policy: .default,
            cursor: .unknown,
            configuration: .default,
            allowCopyFallback: true
        )
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        guard let raw = result?.text.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            Self.logger.info("hotkey selection empty app=\(app.localizedName ?? "unknown", privacy: .public) ms=\(elapsedMs)")
            return nil
        }

        let source = SourceAppInfo(
            bundleIdentifier: result?.sourceApp?.bundleIdentifier ?? app.bundleIdentifier,
            localizedName: result?.sourceApp?.localizedName ?? app.localizedName,
            processIdentifier: result?.sourceApp?.processIdentifier ?? app.processIdentifier
        )
        Self.logger.info("hotkey captured selection len=\(raw.count, privacy: .public) app=\(source.localizedName ?? "unknown", privacy: .public) ms=\(elapsedMs)")
        return CapturedContext(
            origin: .selection,
            text: raw,
            sourceApp: source
        )
    }

    func stop() {
        guard isRunning else { return }
        monitor?.stop()
        isRunning = false
    }
}
