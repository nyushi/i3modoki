public struct Rect: Equatable, Codable {
    public let x, y, width, height: Int
    public init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    public func tiles(_ count: Int) -> [Rect] {
        guard count > 0 else { return [] }
        guard count > 1 else { return [self] }
        let left = width - width / 2
        let rows = count - 1
        var result = [Rect(x, y, left, height)]
        var top = y
        for i in 0..<rows {
            let h = height / rows + (i < height % rows ? 1 : 0)
            result.append(Rect(x + left, top, width / 2, h))
            top += h
        }
        return result
    }
}

public let workspaceNumbers = 0...9

public struct Spaces<ID: Hashable> {
    public private(set) var current = 1
    public private(set) var displays: [UInt32] = []
    public private(set) var shown = [1]
    private var remembered = [UInt32:Int]()
    public func visible(_ n: Int?) -> Bool { n.map(shown.contains) ?? false }
    public var focusedIndex: Int { shown.firstIndex(of:current) ?? 0 }

    // Preserve surviving displays first, then restore detached displays when
    // their previous WS is free. Never duplicate or merge a workspace.
    public mutating func connect(_ ids: [UInt32]) {
        guard !ids.isEmpty, ids.count <= workspaceNumbers.count, Set(ids).count == ids.count, ids != displays else { return }
        let live = Dictionary(uniqueKeysWithValues:zip(displays,shown))
        remembered.merge(live) { _,latest in latest }
        var next = ids.map { live[$0] }
        if !next.contains(current) { next[next.firstIndex(of:nil) ?? 0] = current }
        for i in ids.indices where next[i] == nil {
            if let previous = remembered[ids[i]], !next.contains(previous) { next[i] = previous }
        }
        for i in ids.indices where next[i] == nil {
            next[i] = workspaceNumbers.reversed().first { !next.contains($0) }!
        }
        displays = ids
        shown = next.compactMap { $0 }
    }

    public mutating func cycleDisplay() {
        guard shown.count > 1 else { return }
        let i = focusedIndex
        shown.swapAt(i,(i+1) % shown.count)
    }
    public private(set) var owner: [ID:Int] = [:]
    public init() {}
    public mutating func select(_ n: Int) {
        guard workspaceNumbers.contains(n) else { return }
        if !visible(n) { let i = focusedIndex; shown[i] = n }
        current = n
    }
    public mutating func register(_ id: ID) {
        if owner[id] == nil { owner[id] = current }
    }
    public mutating func forget(_ id: ID) { owner[id] = nil }
    public mutating func move(_ focus: ID?, to n: Int) {
        guard let focus, owner[focus] != nil, workspaceNumbers.contains(n) else { return }
        owner[focus] = n
    }
}
