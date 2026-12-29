public struct Limit {
    public var width, height: Int
    public init(width: Int = 480, height: Int = 320) {
        self.width = width
        self.height = height
    }
}

// Reserve larger minimums first, then split remaining space evenly.
private func split(_ space: Int, _ minimums: [Int]) -> [Int]? {
    guard minimums.reduce(0,+) <= space else { return nil }
    // Equal minimums preserve the stable sort order, including odd pixels.
    if let first = minimums.first, minimums.allSatisfy({ $0 == first }) {
        let base = space / minimums.count
        let extra = space % minimums.count
        return minimums.indices.map { base + ($0 < extra ? 1 : 0) }
    }
    var left = space
    var sizes = minimums
    let indices = minimums.indices.sorted { minimums[$0] > minimums[$1] }
    for (offset,i) in indices.enumerated() {
        let remaining = indices.count - offset
        sizes[i] = max(minimums[i], (left + remaining - 1) / remaining)
        left -= sizes[i]
    }
    return sizes
}

extension Rect {
    func overlaps(_ other: Rect) -> Bool {
        min(x + width, other.x + other.width) > max(x, other.x) &&
        min(y + height, other.y + other.height) > max(y, other.y)
    }

    public func screen(in areas: [Rect]) -> Int? {
        var best: Int?
        var overlap = 0
        for (i,a) in areas.enumerated() {
            let w = max(0, min(x+width,a.x+a.width) - max(x,a.x))
            let h = max(0, min(y+height,a.y+a.height) - max(y,a.y))
            if w*h > overlap { best = i; overlap = w*h }
        }
        return best
    }

    public func layout(_ limits: [Limit]) -> [Rect]? {
        let n = limits.count
        guard n > 0 else { return [] }
        if width >= height && n <= 3 {
            let master = tiles(n)
            if zip(master,limits).allSatisfy({ $0.width >= $1.width && $0.height >= $1.height }) {
                return master
            }
        }
        var best: [Rect]?
        var score = Double.infinity
        let minWidth = limits.lazy.map(\.width).min()!
        let minHeight = limits.lazy.map(\.height).min()!
        for columns in 1...n {
            if minWidth > 0 && columns > width / minWidth { break }
            let rows = (n + columns - 1) / columns
            if minHeight > 0 && rows > height / minHeight { continue }
            var start = 0
            let groups = (0..<columns).map { i -> ArraySlice<Limit> in
                let end = start + n/columns + (i < n%columns ? 1 : 0)
                defer { start = end }
                return limits[start..<end]
            }
            guard let widths = split(width, groups.map({ $0.lazy.map(\.width).max()! })) else { continue }
            var cells = [Rect]()
            cells.reserveCapacity(n)
            var left = x
            var cost = 0.0
            for (group,w) in zip(groups,widths) {
                guard let heights = split(height, group.map(\.height)) else { break }
                var top = y
                for h in heights {
                    let ratio = Double(w) / Double(h)
                    cost += max(ratio / 1.5, 1.5 / ratio)
                    cells.append(Rect(left,top,w,h))
                    top += h
                }
                left += w
            }
            if cells.count == n && cost < score { best = cells; score = cost }
        }
        return best
    }
}

extension Rect {
    public func containsFrame(_ frame: Rect) -> Bool {
        frame.x >= x && frame.y >= y &&
        frame.x + frame.width <= x + width && frame.y + frame.height <= y + height
    }
}

extension Rect {
    // Keep dimensions and search edge-aligned positions, bounding work on the UI thread.
    public func pack(_ windows: [Rect]) -> [Rect]? {
        guard windows.count <= 32 else { return nil }
        let indices = windows.indices.sorted { a,b in
            let p = windows[a], q = windows[b]
            return (p.width,p.height) > (q.width,q.height)
        }
        var placed = [Rect]()
        var result = windows
        var budget = 4000
        func search(_ depth: Int) -> Bool {
            if depth == indices.count { return true }
            let i = indices[depth]
            let w = windows[i]
            let xs = Set([x] + placed.map { $0.x + $0.width }).sorted()
            let ys = Set([y] + placed.map { $0.y + $0.height }).sorted()
            for top in ys where top + w.height <= y + height {
                for left in xs where left + w.width <= x + width {
                    budget -= 1
                    if budget < 0 { return false }
                    let r = Rect(left,top,w.width,w.height)
                    guard r.screen(in: placed) == nil else { continue }
                    result[i] = r
                    placed.append(r)
                    if search(depth + 1) { return true }
                    placed.removeLast()
                }
            }
            return false
        }
        return search(0) ? result : nil
    }
}

extension Rect {
    // Try an existing larger tile before shrinking every other tile in a column.
    public func assignedTiles(_ limits: [Limit]) -> [Rect]? {
        // Keep the split axis predictable even with unequal window minimums.
        if limits.count == 2 {
            let a = limits[0], b = limits[1]
            if width >= height, max(a.height,b.height) <= height,
               let widths = split(width,[a.width,b.width]) {
                return [Rect(x,y,widths[0],height),Rect(x+widths[0],y,widths[1],height)]
            }
            if width < height, max(a.width,b.width) <= width,
               let heights = split(height,[a.height,b.height]) {
                return [Rect(x,y,width,heights[0]),Rect(x,y+heights[0],width,heights[1])]
            }
            return layout(limits)
        }
        // Prefer a grid in which every pair can trade places without reflow.
        if let w = limits.map(\.width).max(), let h = limits.map(\.height).max(),
           let interchangeable = layout(Array(repeating:Limit(width:w,height:h),count:limits.count)) {
            return interchangeable
        }
        guard var cells = layout(limits.map { _ in Limit() }) else { return layout(limits) }
        func fits(_ i: Int, _ r: Rect) -> Bool {
            limits[i].width <= r.width && limits[i].height <= r.height
        }
        for i in cells.indices where !fits(i,cells[i]) {
            guard let j = cells.indices.reversed().first(where: {
                fits(i,cells[$0]) && fits($0,cells[i])
            }) else { return layout(limits) }
            cells.swapAt(i,j)
        }
        return cells
    }

    // Preserve an observed width cap without shrinking the logical tile.
    public func swapTarget(previous: Rect, actual: Rect) -> Rect {
        guard previous.containsFrame(actual), previous.x == actual.x,
              previous.y == actual.y, previous.width - actual.width > 16 else { return self }
        return Rect(x,y,min(width,actual.width),height)
    }
}

extension Rect {
    // Relative position within the usable travel of the window, including
    // negative display origins and a destination smaller than the window.
    public func transferred(from source: Rect, to dest: Rect) -> Rect {
        func offset(_ value: Int, _ old: Int, _ new: Int) -> Int {
            guard old > 0, new > 0 else { return 0 }
            return Int((Double(max(0,min(value,old))) * Double(new) / Double(old)).rounded())
        }
        return Rect(dest.x + offset(x-source.x,source.width-width,dest.width-width),
                    dest.y + offset(y-source.y,source.height-height,dest.height-height),
                    min(width,dest.width),min(height,dest.height))
    }
}

extension Rect {
    public func centeredFloat(actual: Rect? = nil) -> Rect {
        let w = actual?.width ?? max(1,(width * 9 + 5) / 10)
        let h = actual?.height ?? max(1,(height * 9 + 5) / 10)
        return Rect(x + max(0,(width-w)/2), y + max(0,(height-h)/2), w, h)
    }
}
