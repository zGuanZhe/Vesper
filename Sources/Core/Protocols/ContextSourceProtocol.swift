import Foundation

/// Seam for future context sources (clipboard image/text, full-screen image capture, browser tab).
@MainActor
public protocol ContextSourceProtocol: AnyObject {
    var origin: ContextOrigin { get }
    func start(onCapture: @escaping @MainActor (CapturedContext) -> Void)
    func stop()
}
