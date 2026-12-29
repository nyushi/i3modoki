public enum Direction {
    case left, down, up, right

    public var vector: (x: Int, y: Int) {
        switch self {
        case .left: return (-1, 0)
        case .down: return (0, 1)
        case .up: return (0, -1)
        case .right: return (1, 0)
        }
    }
}

extension Rect {
    private var midX: Double { Double(x) + Double(width) / 2 }
    private var midY: Double { Double(y) + Double(height) / 2 }

    public func nearest(_ direction: Direction, in candidates: [Rect]) -> Int? {
        let unit = direction.vector
        var best: Int?
        var distance = Double.infinity
        for (index, rect) in candidates.enumerated() {
            let dx = rect.midX - midX
            let dy = rect.midY - midY
            // Restrict centers to the forward 90-degree sector in AX coordinates.
            let forward = dx * Double(unit.x) + dy * Double(unit.y)
            let lateral = dy * Double(unit.x) - dx * Double(unit.y)
            guard forward > 0, forward >= abs(lateral) else { continue }
            let squared = dx * dx + dy * dy
            if squared < distance {
                best = index
                distance = squared
            }
        }
        return best
    }
}

public func exchange<T: Equatable>(_ order: inout [T], _ a: T, _ b: T) -> Bool {
    guard a != b, let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return false }
    order.swapAt(i, j)
    return true
}

extension Rect {
    public func hit(x px: Int, y py: Int) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }

    public func dropIndex(after: Rect, x: Int, y: Int, tiles: [Rect]) -> Int? {
        guard after.width == width, after.height == height,
              after.x != self.x || after.y != self.y,
              !hit(x:x,y:y) else { return nil }
        return tiles.firstIndex { $0.hit(x:x,y:y) }
    }
}

// Hit-test the pre-drag layout even after a preview has vacated a tile.
public struct HoverTiles {
    public let origin: Rect
    public let tiles: [Rect]
    public init(origin: Rect, tiles: [Rect]) {
        self.origin = origin
        self.tiles = tiles
    }
    public func candidate(x: Int, y: Int) -> Int? {
        guard !origin.hit(x:x,y:y) else { return nil }
        return tiles.firstIndex { $0.hit(x:x,y:y) }
    }
}

extension Direction {
    // Enter at the requested edge. Equal edges retain management order.
    public func entryIndex(in frames: [Rect]) -> Int? {
        func edge(_ r: Rect) -> Int {
            switch self {
            case .left: return r.x
            case .right: return -(r.x + r.width)
            case .up: return r.y
            case .down: return -(r.y + r.height)
            }
        }
        return frames.indices.min { edge(frames[$0]) < edge(frames[$1]) }
    }
}

public enum DropZone: Equatable {
    case center
    case edge(Direction)
}

extension Rect {
    // The middle half of each axis is the swap target. In a corner use
    // relative distance, so portrait and landscape tiles behave alike.
    public func dropZone(x px: Int, y py: Int) -> DropZone? {
        guard hit(x:px,y:py) else { return nil }
        let dx = (Double(px-x)+0.5)/Double(width)
        let dy = (Double(py-y)+0.5)/Double(height)
        let side = min(dx,1-dx), vertical = min(dy,1-dy)
        if min(side,vertical) >= 0.25 { return .center }
        if side < vertical { return .edge(dx < 0.5 ? .left : .right) }
        return .edge(dy < 0.5 ? .up : .down)
    }
}
