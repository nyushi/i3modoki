public struct VerifiedLayouts<ID: Equatable> {
    // Replacing a workspace entry discards its tree and edge undo together.
    private struct Entry {
        let screens: [Rect]
        var ids: [ID]
        var frames: [Rect]
        var tree: SplitTree?
        var previousEdge: (index: Int, direction: Direction, frames: [Rect])?
    }

    private var entries: [Int: Entry] = [:]
    public init() {}

    public mutating func record(_ n: Int, _ screens: [Rect], _ ids: [ID], _ frames: [Rect], tree: SplitTree? = nil) {
        entries[n] = Entry(screens: screens, ids: ids, frames: frames, tree: tree)
    }

    public func matches(_ n: Int, _ screens: [Rect], _ ids: [ID], _ frames: [Rect]) -> Bool {
        guard let entry = entries[n] else { return false }
        return entry.screens == screens && entry.ids == ids && entry.frames == frames
    }

    public mutating func swapped(_ n: Int, _ a: ID, _ newA: Rect, _ b: ID, _ newB: Rect) {
        guard var entry = entries[n], entry.ids.count == entry.frames.count,
              let i = entry.ids.firstIndex(of: a), let j = entry.ids.firstIndex(of: b) else { return }
        entry.previousEdge = nil
        entry.ids.swapAt(i,j)
        entry.frames[i] = newB
        entry.frames[j] = newA
        entries[n] = entry
    }

    public func frame(_ n: Int, for id: ID) -> Rect? {
        guard let entry = entries[n], let i = entry.ids.firstIndex(of:id),
              entry.frames.indices.contains(i) else { return nil }
        return entry.frames[i]
    }

    public func restored(_ n: Int, _ screens: [Rect], _ ids: [ID]) -> [Rect]? {
        guard let entry = entries[n], entry.screens == screens,
              entry.ids == ids, entry.frames.count == ids.count else { return nil }
        return entry.frames
    }

    // Never apply stale geometry to a different group or screen.
    public func repairs(_ n: Int, area: Rect, ids: [ID], actual: [Rect?]) -> [(ID,Rect,Rect)] {
        guard actual.count == ids.count, let targets = restored(n,[area],ids) else { return [] }
        return ids.indices.compactMap { i in
            guard let frame = actual[i], frame != targets[i] else { return nil }
            return (ids[i],frame,targets[i])
        }
    }

    /// A closed window invalidates a layout's exact group and its undo geometry.
    public mutating func forget(_ id: ID) {
        for n in Array(entries.keys) where entries[n]?.ids.contains(id) == true { entries[n] = nil }
    }

    public mutating func replace(_ old: ID, with new: ID) {
        for n in Array(entries.keys) {
            if let i = entries[n]?.ids.firstIndex(of:old) { entries[n]?.ids[i] = new }
        }
    }

    public mutating func recordResize(_ n: Int, ids: [ID], frames: [Rect]) -> Bool {
        guard let entry = entries[n], entry.ids == ids, ids.count == frames.count else { return false }
        record(n,entry.screens,ids,frames)
        return true
    }

    public mutating func copyGeometry(_ n: Int, from other: Self, frames: [Rect], tree: SplitTree? = nil) {
        guard let entry = other.entries[n], entry.ids.count == frames.count else { return }
        record(n,entry.screens,entry.ids,frames)
        if let area = entry.screens.first {
            entries[n]?.tree = tree ?? SplitTree.read(frames,in:area)
        }
    }

    public mutating func rememberEdge(_ n: Int, index: Int, direction: Direction, frames: [Rect]) {
        entries[n]?.previousEdge = (index,direction,frames)
    }

    public func edgeToggle(_ n: Int, ids: [ID], area: Rect, cells: [Rect], index: Int,
                           direction: Direction, limits: [Limit]) -> (SplitTree,[Rect])? {
        if let previous = entries[n]?.previousEdge, previous.index == index, previous.direction == direction,
           matches(n,[area],ids,cells), let tree = SplitTree.read(previous.frames,in:area) {
            return (tree,previous.frames)
        }
        guard let tree = SplitTree.toggledEdge(index,toward:direction,cells:cells,area:area),
              let frames = tree.proposed(in:area,limits:limits) else { return nil }
        return (tree,frames)
    }

    public func tree(_ n: Int, ids: [ID]) -> SplitTree? {
        guard entries[n]?.ids == ids else { return nil }
        return entries[n]?.tree
    }

    public func projected(_ n: Int, area: Rect, ids: [ID], limits: [Limit]) -> [Rect]? {
        if let exact = restored(n,[area],ids) { return exact }
        return tree(n,ids:ids)?.frames(in:area,limits:limits)
    }

    public func area(_ n: Int, ids: [ID]) -> Rect? {
        guard let entry = entries[n], entry.ids == ids, entry.screens.count == 1 else { return nil }
        return entry.screens[0]
    }
}
