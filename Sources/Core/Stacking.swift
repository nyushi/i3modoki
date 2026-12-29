public struct StackEntry: Equatable {
    public let pid: Int32
    public let frame: Rect
    public init(_ pid: Int32, _ frame: Rect) {
        self.pid = pid
        self.frame = frame
    }

    // AX and Quartz can round display coordinates differently. Do not guess
    // between two windows of the same application with identical bounds.
    public func index(in stack: [StackEntry]) -> Int? {
        var match: Int?
        for i in stack.indices where stack[i].pid == pid {
            let r = stack[i].frame
            if abs(frame.x-r.x) <= 2 && abs(frame.y-r.y) <= 2 &&
                abs(frame.width-r.width) <= 2 && abs(frame.height-r.height) <= 2 {
                guard match == nil else { return nil }
                match = i
            }
        }
        return match
    }

    public static func covered(in stack: [StackEntry], pinned: [StackEntry]) -> Bool? {
        let indices = Set(pinned.compactMap { $0.index(in:stack) })
        guard indices.count == pinned.count else { return nil }
        for i in indices {
            let r = stack[i].frame
            for j in 0..<i where !indices.contains(j) {
                if r.overlaps(stack[j].frame) { return true }
            }
        }
        return false
    }
}

// Chrome exposes some picture-in-picture panels as AXStandardWindow.
// Unknown AX values are distinct from explicit disabled controls.
public enum ChromePanel {
    public static func excluded(layer: Int?, minimize: Bool?, zoom: Bool?, close: Bool?) -> Bool {
        if let layer, layer > 0 { return true }
        return minimize == false && zoom == false && close == false
    }
}
