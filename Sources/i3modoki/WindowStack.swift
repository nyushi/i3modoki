import AppKit
import Core

// One short-lived snapshot per discovery pass. Loading is deferred until
// an uncached Chrome window needs its layer, never shared between events.
final class WindowStack {
    private lazy var rows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
    ) as? [[String: Any]]

    private func entry(_ row: [String: Any]) -> StackEntry? {
        guard let pid = row[kCGWindowOwnerPID as String] as? Int32,
              let bounds = row[kCGWindowBounds as String] as? [String: Any],
              let f = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        guard let frame = validatedWindowRect(Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)) else { return nil }
        return StackEntry(pid, frame)
    }

    func normalWindows() -> [StackEntry]? {
        rows?.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let window = entry(row), window.pid != getpid(),
                  window.frame.width > 1, window.frame.height > 1 else { return nil }
            return window
        }
    }

    private lazy var layers: [(StackEntry, Int)] = (rows ?? []).compactMap { row in
        guard let level = row[kCGWindowLayer as String] as? Int,
              let window = entry(row) else { return nil }
        return (window, level)
    }
    private lazy var windows = layers.map { $0.0 }

    func layer(of window: Window) -> Int? {
        guard let frame = window.frame,
              let index = StackEntry(window.pid, frame).index(in: windows) else { return nil }
        return layers[index].1
    }
}
