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

// AX providers are external processes. Validate before any narrowing conversion
// or layout arithmetic; a million points is well outside normal display bounds.
public func validWindowCoordinate(_ value: Double) -> Bool {
    value.isFinite && (-1_000_000...1_000_000).contains(value)
}

public func validatedWindowRect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect? {
    guard validWindowCoordinate(x), validWindowCoordinate(y),
          width.isFinite, height.isFinite,
          (1...1_000_000).contains(width), (1...1_000_000).contains(height) else { return nil }
    return Rect(Int(x), Int(y), Int(width), Int(height))
}

public let workspaceNumbers = 0...9

public struct Spaces<ID: Hashable> {
    public private(set) var current = 1
    public private(set) var displays: [UInt32] = []
    public private(set) var shown = [1]
    // Unassigned workspaces open on the primary display. Only an explicit
    // swap or allocation of a new display changes a workspace's home.
    private var home = [Int:UInt32]()
    private var remembered = [UInt32:Int]()
    public func visible(_ n: Int?) -> Bool { n.map(shown.contains) ?? false }
    public var focusedIndex: Int { shown.firstIndex(of:current) ?? 0 }

    // Preserve surviving displays first, then restore detached displays when
    // their previous WS is free. Never duplicate or merge a workspace.
    public mutating func connect(_ ids: [UInt32]) {
        guard !ids.isEmpty, ids.count <= workspaceNumbers.count, Set(ids).count == ids.count, ids != displays else { return }
        let live = Dictionary(uniqueKeysWithValues:zip(displays,shown))
        for (id,n) in live where home[n] == nil || home[n] == id {
            remembered[id] = n
        }
        var next = [Int?](repeating:nil,count:ids.count)
        // A disconnected display's current WS may have been temporarily
        // borrowed by another display. Return it when its home comes back.
        for i in ids.indices {
            if let n = live[ids[i]], home[n] == nil || home[n] == ids[i] {
                next[i] = n
            }
        }
        if !next.contains(current) {
            let target = home[current].flatMap { ids.firstIndex(of:$0) }
            next[target ?? next.firstIndex(of:nil) ?? 0] = current
        }
        for i in ids.indices where next[i] == nil {
            let id = ids[i]
            if let previous = remembered[id], !next.contains(previous),
               home[previous] == nil || home[previous] == id {
                next[i] = previous
            } else if let assigned = workspaceNumbers.reversed().first(where: {
                home[$0] == id && !next.contains($0)
            }) {
                next[i] = assigned
            }
        }
        for i in ids.indices where next[i] == nil {
            let free = workspaceNumbers.reversed().filter { !next.contains($0) }
            let n = free.first { home[$0] == nil } ?? free[0]
            next[i] = n
            if home[n] == nil { home[n] = ids[i] }
        }
        displays = ids
        shown = next.compactMap { $0 }
    }

    public mutating func cycleDisplay() {
        guard shown.count > 1 else { return }
        let i = focusedIndex
        let j = (i+1) % shown.count
        shown.swapAt(i,j)
        home[shown[i]] = displays[i]
        home[shown[j]] = displays[j]
    }
    public private(set) var owner: [ID:Int] = [:]
    public init() {}
    public mutating func select(_ n: Int) {
        guard workspaceNumbers.contains(n) else { return }
        if !visible(n) {
            let i = home[n].flatMap { displays.firstIndex(of:$0) } ?? 0
            shown[i] = n
        }
        current = n
    }
    public mutating func register(_ id: ID, initialWorkspace: Int? = nil) {
        guard owner[id] == nil else { return }
        owner[id] = initialWorkspace.flatMap { workspaceNumbers.contains($0) ? $0 : nil } ?? current
    }
    public mutating func forget(_ id: ID) { owner[id] = nil }
    public mutating func move(_ focus: ID?, to n: Int) {
        guard let focus, owner[focus] != nil, workspaceNumbers.contains(n) else { return }
        owner[focus] = n
    }
}

// Keep the display mapping independent of the process-local AX handles.
public struct DisplaySession: Codable {
    fileprivate let displays: [UInt32]
    fileprivate let shown: [Int]
    fileprivate let current: Int
    fileprivate let home: [Int:UInt32]
    fileprivate let remembered: [UInt32:Int]
}

extension Spaces {
    public var displaySession: DisplaySession {
        DisplaySession(displays: displays, shown: shown, current: current, home: home, remembered: remembered)
    }

    public mutating func resume(_ state: DisplaySession) -> Bool {
        let live = displays
        guard !live.isEmpty, state.displays.count == state.shown.count,
              Set(state.displays).count == state.displays.count,
              Set(state.shown).count == state.shown.count,
              state.shown.contains(state.current), state.shown.allSatisfy(workspaceNumbers.contains),
              state.home.keys.allSatisfy(workspaceNumbers.contains),
              state.remembered.values.allSatisfy(workspaceNumbers.contains) else { return false }
        displays = state.displays
        shown = state.shown
        current = state.current
        home = state.home
        remembered = state.remembered
        connect(live)
        return true
    }
}
