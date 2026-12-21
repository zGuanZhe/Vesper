import AppKit
import Foundation
import GlintCore
import OpenSelection

@MainActor
final class SelectionCaptureService: ContextSourceProtocol {
    let origin: ContextOrigin = .selection

    var isEnabled: () -> Bool = { true }
    var isOwnWindowKey: () -> Bool = { false }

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
            mon.isSuppressed = { [weak self] in
                guard let self else { return true }
                return !self.isEnabled() || self.isOwnWindowKey()
            }
            mon.onSelection = { result in
                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let source = SourceAppInfo(
                    bundleIdentifier: result.sourceApp?.bundleIdentifier,
                    localizedName: result.sourceApp?.localizedName,
                    processIdentifier: result.sourceApp?.processIdentifier
                )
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

    func stop() {
        guard isRunning else { return }
        monitor?.stop()
        isRunning = false
    }
}
