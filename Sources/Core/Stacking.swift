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
        let matches = stack.indices.filter { i in
            let r = stack[i].frame
            return stack[i].pid == pid && abs(frame.x-r.x) <= 2 && abs(frame.y-r.y) <= 2 &&
                abs(frame.width-r.width) <= 2 && abs(frame.height-r.height) <= 2
        }
        return matches.count == 1 ? matches.first : nil
    }

    public static func covered(in stack: [StackEntry], pinned: [StackEntry]) -> Bool? {
        let indices = Set(pinned.compactMap { $0.index(in:stack) })
        guard indices.count == pinned.count else { return nil }
        for i in indices {
            let r = stack[i].frame
            for j in 0..<i where !indices.contains(j) {
                let other = stack[j].frame
                if min(r.x+r.width,other.x+other.width) > max(r.x,other.x) &&
                   min(r.y+r.height,other.y+other.height) > max(r.y,other.y) { return true }
            }
        }
        return false
    }
}
