import Foundation
import Darwin
import VesperCore

public final class LocalFileSecretStore: SecretStoreProtocol, @unchecked Sendable {
    public static let shared = LocalFileSecretStore()

    private let lock = NSLock()
    private let fileURL: URL
    private var cache: [String: String]?

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.fileURL = support.appendingPathComponent("Vesper/secrets.json")
        }
    }

    public func get(account: String) -> String? {
        lock.withLock {
            loadLocked()[account]
        }
    }

    @discardableResult
    public func set(_ value: String, account: String) -> Bool {
        lock.withLock {
            var store = loadLocked()
            if value.isEmpty {
                store.removeValue(forKey: account)
            } else {
                store[account] = value
            }
            guard saveLocked(store) else { return false }
            cache = store
            return true
        }
    }

    @discardableResult
    public func delete(account: String) -> Bool {
        lock.withLock {
            var store = loadLocked()
            store.removeValue(forKey: account)
            guard saveLocked(store) else { return false }
            cache = store
            return true
        }
    }

    private func loadLocked() -> [String: String] {
        if let cache { return cache }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            cache = [:]
            return [:]
        }
        cache = dict
        return dict
    }

    private func saveLocked(_ data: [String: String]) -> Bool {
        let dir = fileURL.deletingLastPathComponent()
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }
        } catch {
            return false
        }

        let tmpURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")
        let tmpPath = tmpURL.path
        defer {
            if FileManager.default.fileExists(atPath: tmpPath) {
                unlink(tmpPath)
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let encoded = try? encoder.encode(data) else { return false }

        let fd = open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_TRUNC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        fchmod(fd, S_IRUSR | S_IWUSR)

        var ok = false
        defer {
            close(fd)
            if !ok { unlink(tmpPath) }
        }

        let wrote = encoded.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var remaining = raw.count
            var ptr = base
            while remaining > 0 {
                let n = write(fd, ptr, remaining)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                remaining -= n
                ptr = ptr.advanced(by: n)
            }
            return true
        }
        guard wrote else { return false }

        if fcntl(fd, F_FULLFSYNC) < 0 {
            _ = fsync(fd)
        }
        ok = true
        return rename(tmpPath, fileURL.path) == 0
    }
}
