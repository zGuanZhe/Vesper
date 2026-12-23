import Foundation
import VesperCore

/// Zero-polling filesystem bridge watching `~/Library/Application Support/Vesper/inbox/` via
/// kernel `DispatchSourceFileSystemObject` (`EVFILT_VNODE`) for official hook events from
/// Antigravity Desktop, Claude Code, Codex, or other local agents.
@MainActor
final class ExternalAgentBridge {
    let inboxDirectory: URL
    var onEvent: ((ExternalAgentEvent) -> Void)?

    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var processedEventIDs: Set<String> = []

    init(inboxDirectory: URL = ExternalAgentBridge.defaultInboxDirectory) {
        self.inboxDirectory = inboxDirectory
    }

    static var defaultInboxDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Vesper/inbox", isDirectory: true)
    }

    static var isAntigravityHookInstalled: Bool {
        let hooksURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/hooks.json")
        guard let text = try? String(contentsOf: hooksURL, encoding: .utf8) else { return false }
        return text.contains("vesper-companion-bridge")
    }

    func start() {
        stop()
        do {
            try FileManager.default.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        } catch {
            return
        }

        // Sweep any stale leftovers from before app launch (> 3 min old) without replaying ancient notifications.
        drainInbox(replayFreshEvents: false)

        let fd = open(inboxDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        self.fileDescriptor = fd

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename],
            queue: .main
        )
        dispatchSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.drainInbox(replayFreshEvents: true)
            }
        }
        dispatchSource.setCancelHandler {
            close(fd)
        }
        dispatchSource.resume()
        self.source = dispatchSource
    }

    func stop() {
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }

    private func drainInbox(replayFreshEvents: Bool) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: inboxDirectory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let jsonFiles = entries
            .filter { $0.pathExtension.lowercased() == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        for fileURL in jsonFiles {
            defer { try? FileManager.default.removeItem(at: fileURL) }
            guard replayFreshEvents else { continue }
            guard let data = try? Data(contentsOf: fileURL),
                  let event = ExternalAgentEvent.decode(from: data) else { continue }
            guard !processedEventIDs.contains(event.id) else { continue }
            processedEventIDs.insert(event.id)
            if processedEventIDs.count > 200 {
                processedEventIDs.removeAll(keepingCapacity: true)
            }
            onEvent?(event)
        }
    }
}
