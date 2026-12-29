// Leaves index the workspace's ordered window group, never global window order.
// An internal node retains the measured ratio of its two child regions.
public indirect enum SplitTree {
    case tile(Int)
    case split(sideBySide: Bool, fraction: Double, SplitTree, SplitTree)

    // Import the automatic layout or a user-resized grid. Only accept exact
    // partitions so an incomplete placement cannot become a permanent layout.
    public static func read(_ cells: [Rect], in area: Rect) -> SplitTree? {
        guard !cells.isEmpty, cells.allSatisfy({ $0.width > 0 && $0.height > 0 && area.containsFrame($0) }) else { return nil }
        func build(_ ids: [Int], _ region: Rect) -> SplitTree? {
            if ids.count == 1 { return cells[ids[0]] == region ? .tile(ids[0]) : nil }
            for horizontal in [true,false] {
                let length = horizontal ? region.width : region.height
                let start = horizontal ? region.x : region.y
                func offset(_ i: Int) -> Int { (horizontal ? cells[i].x : cells[i].y) - start }
                func end(_ i: Int) -> Int { offset(i) + (horizontal ? cells[i].width : cells[i].height) }
                for cut in Set(ids.map(end)).sorted() where cut > 0 && cut < length {
                    let first = ids.filter { end($0) <= cut }
                    let second = ids.filter { offset($0) >= cut }
                    guard !second.isEmpty, first.count + second.count == ids.count else { continue }
                    let (a,b) = region.partition(horizontal,cut)
                    guard let left = build(first,a), let right = build(second,b) else { return nil }
                    return .split(sideBySide:horizontal,fraction:Double(cut)/Double(length),left,right)
                }
            }
            return nil
        }
        return build(Array(cells.indices),area)
    }

    private func removing(_ index: Int) -> SplitTree? {
        switch self {
        case .tile(let i): return i == index ? nil : self
        case let .split(axis,ratio,a,b):
            let first = a.removing(index), second = b.removing(index)
            guard let first, let second else { return first ?? second }
            return .split(sideBySide:axis,fraction:ratio,first,second)
        }
    }

    private func contains(_ index: Int) -> Bool {
        switch self {
        case .tile(let i): return i == index
        case let .split(_,_,a,b): return a.contains(index) || b.contains(index)
        }
    }

    public func movingToEdge(_ index: Int, _ direction: Direction) -> SplitTree? {
        guard contains(index), let rest = removing(index) else { return nil }
        let v = direction.vector
        let leading = v.x + v.y < 0
        return .split(sideBySide:v.x != 0,fraction:0.5,
                      leading ? .tile(index) : rest,leading ? rest : .tile(index))
    }

    public func frames(in area: Rect, limits: [Limit]) -> [Rect]? {
        var result = Array(repeating: area, count: limits.count)
        var assigned = Array(repeating: false, count: limits.count)
        // Measure each subtree once. Reverse postorder visits the right
        // child first, so fill consumes the cuts in that same order.
        var cuts: [(leading: Int, trailing: Int)] = []
        cuts.reserveCapacity(limits.count)
        func minimum(_ tree: SplitTree) -> Limit? {
            switch tree {
            case .tile(let i): return limits.indices.contains(i) ? limits[i] : nil
            case let .split(axis,_,a,b):
                guard let x = minimum(a), let y = minimum(b) else { return nil }
                cuts.append(axis ? (x.width, y.width) : (x.height, y.height))
                return Limit(width:axis ? x.width+y.width : max(x.width,y.width),
                             height:axis ? max(x.height,y.height) : x.height+y.height)
            }
        }
        func fill(_ tree: SplitTree, _ region: Rect) -> Bool {
            switch tree {
            case .tile(let i):
                guard !assigned[i],
                      region.width >= limits[i].width, region.height >= limits[i].height else { return false }
                assigned[i] = true
                result[i] = region
                return true
            case let .split(axis,ratio,a,b):
                guard let bounds = cuts.popLast(), ratio > 0, ratio < 1 else { return false }
                let length = axis ? region.width : region.height
                let low = bounds.leading
                let high = length - bounds.trailing
                guard low <= high else { return false }
                let cut = min(high,max(low,Int((Double(length)*ratio).rounded())))
                let (first,second) = region.partition(axis,cut)
                return fill(b,second) && fill(a,first)
            }
        }
        // A full binary tree has one more leaf than cuts. With unique,
        // in-range indices this also proves every result slot is assigned.
        guard minimum(self) != nil, cuts.count == limits.count - 1, fill(self,area) else { return nil }
        return result
    }
}

extension Rect {
    fileprivate func partition(_ horizontal: Bool, _ cut: Int) -> (Rect,Rect) {
        if horizontal { return (Rect(x,y,cut,height),Rect(x+cut,y,width-cut,height)) }
        return (Rect(x,y,width,cut),Rect(x,y+cut,width,height-cut))
    }

    // A full edge is already the requested outer split. Partial edges can
    // expand to span the screen, even if another tile's centre is diagonal.
    public func edgeMove(_ source: Int, toward direction: Direction, cells: [Rect]) -> EdgeMove {
        guard cells.indices.contains(source), cells.count > 1 else { return .stay }
        let r = cells[source]
        let v = direction.vector
        let horizontal = v.x != 0
        func leading(_ f: Rect) -> Int { horizontal ? f.x : f.y }
        func trailing(_ f: Rect) -> Int { leading(f) + (horizontal ? f.width : f.height) }
        func span(_ f: Rect) -> Range<Int> {
            horizontal ? f.y..<(f.y+f.height) : f.x..<(f.x+f.width)
        }
        let negative = v.x + v.y < 0
        let atEdge = negative ? leading(r) == leading(self) : trailing(r) == trailing(self)
        if atEdge { return span(r) == span(self) ? .stay : .split }
        let neighbours = cells.indices.filter { i in
            let touches = negative ? trailing(cells[i]) == leading(r) : leading(cells[i]) == trailing(r)
            return touches && span(r).overlaps(span(cells[i]))
        }
        func center(_ f: Rect) -> Int { span(f).lowerBound + span(f).upperBound }
        guard let best = neighbours.min(by: {
            abs(center(cells[$0])-center(r)) < abs(center(cells[$1])-center(r))
        }) else { return .stay }
        return .swap(best)
    }
}

public enum EdgeMove: Equatable { case stay, swap(Int), split }

extension SplitTree {
    // Collapse the source branch first, then split just the destination leaf.
    public func inserting(_ source: Int, beside target: Int, toward direction: Direction) -> SplitTree? {
        guard source != target, contains(source), contains(target),
              let rest = removing(source) else { return nil }
        func insert(_ node: SplitTree) -> SplitTree {
            switch node {
            case .tile(let i):
                guard i == target else { return node }
                let v = direction.vector
                let first = v.x + v.y < 0
                return .split(sideBySide:v.x != 0, fraction:0.5,
                              first ? .tile(source) : node, first ? node : .tile(source))
            case let .split(axis,ratio,a,b):
                return .split(sideBySide:axis,fraction:ratio,insert(a),insert(b))
            }
        }
        return insert(rest)
    }
}

extension SplitTree {
    // Prefer the same starting sizes as automatic tiling, but allow narrow
    // splits when the screen cannot accommodate those estimates.
    public func proposed(in area: Rect, limits: [Limit]) -> [Rect]? {
        let preferred = limits.map { Limit(width:max(480,$0.width),height:max(320,$0.height)) }
        return frames(in:area,limits:preferred) ?? frames(in:area,limits:limits)
    }

    // AX can accept a resize while clamping it to an application's minimum.
    // Keep measurements local to this operation until the whole layout fits.
    public func refit(in area: Rect, targets: [Rect], actual: [Rect],
                      limits: inout [Limit]) -> [Rect]? {
        guard targets.count == actual.count, limits.count == actual.count else { return nil }
        for i in targets.indices {
            if actual[i].width > targets[i].width {
                limits[i].width = max(limits[i].width,actual[i].width)
            }
            if actual[i].height > targets[i].height {
                limits[i].height = max(limits[i].height,actual[i].height)
            }
        }
        return proposed(in:area,limits:limits)
    }
}

extension SplitTree {
    // Keep the outer tile on its edge. Read the other two in visual order,
    // independent of registration order or previous window exchanges.
    public static func toggledEdge(_ index: Int, toward direction: Direction,
                                   cells: [Rect], area: Rect) -> SplitTree? {
        guard cells.count == 3, cells.indices.contains(index),
              read(cells,in:area) != nil else { return nil }
        let v = direction.vector
        let horizontal = v.x != 0
        let leading = v.x + v.y < 0
        func start(_ r: Rect) -> Int { horizontal ? r.x : r.y }
        func size(_ r: Rect) -> Int { horizontal ? r.width : r.height }
        func span(_ r: Rect) -> Int { horizontal ? r.height : r.width }
        let source = cells[index]
        guard span(source) == span(area),
              start(source) == start(area) + (leading ? 0 : size(area)-size(source)) else { return nil }
        let rest = cells.indices.filter { $0 != index }.sorted {
            let a = cells[$0], b = cells[$1]
            return (a.y,a.x) < (b.y,b.x)
        }
        let line = span(cells[rest[0]]) == span(area)
        let pair = SplitTree.split(sideBySide:line ? !horizontal : horizontal,
                                   fraction:0.5,.tile(rest[0]),.tile(rest[1]))
        return .split(sideBySide:horizontal,fraction:line ? 0.5 : (leading ? 1.0/3 : 2.0/3),
                      leading ? .tile(index) : pair,leading ? pair : .tile(index))
    }
}
