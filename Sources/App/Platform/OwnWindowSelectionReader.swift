import AppKit
import ApplicationServices
import CoreGraphics

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

struct OwnWindowSelectionReader: Sendable {
    static let maxDepth = 16

    @MainActor
    func selectedText(in window: NSWindow) async -> String? {
        let windowNumber = CGWindowID(window.windowNumber)
        guard windowNumber > 0 else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.selectedText(windowNumber: windowNumber))
            }
        }
    }

    static func selectedText(windowNumber: CGWindowID) -> String? {
        let app = AXUIElementCreateApplication(getpid())
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return nil
        }
        for window in windows {
            var id: CGWindowID = 0
            guard _AXUIElementGetWindow(window, &id) == .success, id == windowNumber else {
                continue
            }
            return findSelectedText(in: window, depth: 0)
        }
        return nil
    }

    private static func findSelectedText(in element: AXUIElement, depth: Int) -> String? {
        guard depth <= maxDepth else { return nil }

        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String {
            // Skip text inputs so editing our own composer never creates a floating quote chip.
            if role == (kAXTextFieldRole as String) || role == (kAXTextAreaRole as String) {
                return nil
            }
        }

        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
           let raw = selectedRef as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }
        for child in children {
            if let found = findSelectedText(in: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}
