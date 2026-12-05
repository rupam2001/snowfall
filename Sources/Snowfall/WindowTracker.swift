import AppKit
import CoreGraphics

/// Polls the on-screen application windows (front to back) so snow can settle on their
/// top edges. Window frames are readable without Screen Recording permission.
final class WindowTracker {
    static let shared = WindowTracker()

    struct Window {
        let id: Int
        /// AppKit global coordinates (origin bottom-left of the primary display).
        let frame: CGRect
    }

    /// Front-most first.
    private(set) var windows: [Window] = []
    private(set) var generation = 0
    private var lastPoll: CFTimeInterval = 0
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func poll(now: CFTimeInterval) {
        guard now - lastPoll >= 1.0 / 30.0 else { return }
        lastPoll = now
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryHeight = primary.frame.height
        var result: [Window] = []
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != ownPID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let id = info[kCGWindowNumber as String] as? Int,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cg = CGRect(dictionaryRepresentation: dict),
                  cg.width >= 120, cg.height >= 60 else { continue }
            // Flip from CoreGraphics (top-left origin) to AppKit (bottom-left origin).
            let frame = CGRect(x: cg.minX, y: primaryHeight - cg.maxY, width: cg.width, height: cg.height)
            result.append(Window(id: id, frame: frame))
        }
        windows = result
        generation &+= 1
    }

    /// Whether a global point is hidden behind any window in front of `index`.
    func isCovered(_ p: CGPoint, inFrontOf index: Int) -> Bool {
        var i = 0
        while i < index && i < windows.count {
            if windows[i].frame.contains(p) { return true }
            i += 1
        }
        return false
    }
}
