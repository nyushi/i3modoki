public struct VerifiedLayouts<ID: Equatable> {
    private var entries: [Int: (screens: [Rect], ids: [ID], frames: [Rect])] = [:]
    public init() {}

    public mutating func record(_ n: Int, _ screens: [Rect], _ ids: [ID], _ frames: [Rect]) {
        entries[n] = (screens, ids, frames)
    }

    public func matches(_ n: Int, _ screens: [Rect], _ ids: [ID], _ frames: [Rect]) -> Bool {
        guard let entry = entries[n] else { return false }
        return entry.screens == screens && entry.ids == ids && entry.frames == frames
    }
}

public struct SwitchQueue {
    private var pending: Int?
    public init() {}
    public mutating func request(_ n: Int) { pending = n }
    public mutating func take() -> Int? {
        defer { pending = nil }
        return pending
    }
}
public func canHideTogether(_ owners: [Int?], current: Int) -> Bool {
    !owners.isEmpty && owners.allSatisfy { $0 != nil && $0 != current }
}

public func pairPlan<ID>(_ a: ID, _ first: Rect, _ b: ID, _ second: Rect) -> [(ID,Rect)] {
    [(a,second), (b,first)]
}

extension VerifiedLayouts {
    public mutating func swapped(_ n: Int, _ a: ID, _ newA: Rect, _ b: ID, _ newB: Rect) {
        guard var entry = entries[n], entry.ids.count == entry.frames.count,
              let i = entry.ids.firstIndex(of: a), let j = entry.ids.firstIndex(of: b) else { return }
        entry.ids.swapAt(i,j)
        entry.frames[i] = newB
        entry.frames[j] = newA
        entries[n] = entry
    }
}

public enum HideDecision { case leaveHidden, claimBeforeRequest, park }
public func hideDecision(hidden: Bool?, owned: Bool) -> HideDecision {
    guard let hidden else { return owned ? .leaveHidden : .park }
    return hidden ? .leaveHidden : .claimBeforeRequest
}

extension VerifiedLayouts {
    public func frame(_ n: Int, for id: ID) -> Rect? {
        guard let entry = entries[n], let i = entry.ids.firstIndex(of:id),
              entry.frames.indices.contains(i) else { return nil }
        return entry.frames[i]
    }
}

public struct OverviewState {
    public init() {}
    public private(set) var active = false
    private var opened: Double?
    private var seen = false
    private var absent = 0
    public enum Action { case none, reveal, finish, cancel }

    public mutating func update(_ visible: Bool?, at now: Double, requested: Bool = false) -> Action {
        if !active {
            guard requested || visible == true else { return .none }
            active = true
            opened = now
            seen = visible == true
            absent = 0
            return .reveal
        }
        if visible == true { seen = true; absent = 0; return .none }
        if visible == false { absent += 1 }
        if seen && absent >= 2 { active = false; return .finish }
        if now - (opened ?? now) >= (seen ? 120 : 3) { active = false; return .cancel }
        return .none
    }
}

extension VerifiedLayouts {
    public func restored(_ n: Int, _ screens: [Rect], _ ids: [ID]) -> [Rect]? {
        guard let entry = entries[n], entry.screens == screens,
              entry.ids == ids, entry.frames.count == ids.count else { return nil }
        return entry.frames
    }
}

// Use monotonic time. A temporarily incomplete monitor set is common on wake.
public struct DisplayRecovery<Snapshot: Equatable> {
    private var previous: Snapshot?
    private var stableSince = 0.0
    private var deadline = 0.0
    public private(set) var sleeping = false
    public private(set) var pending = false
    public init() {}
    public mutating func sleep() {
        sleeping = true
        pending = true
        previous = nil
    }
    public mutating func change(at now: Double, wake: Bool = false) {
        if wake {
            sleeping = false
            deadline = now + 5
        }
        pending = true
        previous = nil
    }
    public mutating func ready(_ snapshot: Snapshot?, at now: Double, missingDisplay: Bool) -> Bool {
        guard pending, !sleeping else { return false }
        guard let snapshot else { previous = nil; return false }
        if previous != snapshot {
            previous = snapshot
            stableSince = now
            return false
        }
        guard now - stableSince >= (now < deadline ? 1.2 : 0.45),
              !missingDisplay || now >= deadline else { return false }
        pending = false
        deadline = 0
        return true
    }
}

extension VerifiedLayouts {
    // Never apply stale geometry to a different group or screen.
    public func repairs(_ n: Int, area: Rect, ids: [ID], actual: [Rect?]) -> [(ID,Rect,Rect)] {
        guard actual.count == ids.count, let targets = restored(n,[area],ids) else { return [] }
        return ids.indices.compactMap { i in
            guard let frame = actual[i], frame != targets[i] else { return nil }
            return (ids[i],frame,targets[i])
        }
    }
}

// Only match windows from one process and one wake interval. Never use
// enumeration order to distinguish multiple terminal sessions.
public struct WakeIdentity {
    let identifier: String?
    let frame: Rect?
    public init(_ identifier: String?, _ frame: Rect?) {
        self.identifier = identifier?.isEmpty == false ? identifier : nil
        self.frame = frame
    }

    public static func matches(old: [Self], new: [Self]) -> [(Int,Int)] {
        var result = [(Int,Int)]()
        for i in old.indices {
            let a = old[i]
            if let key = a.identifier, old.filter({ $0.identifier == key }).count == 1 {
                let hits = new.indices.filter { new[$0].identifier == key }
                if hits.count == 1 { result.append((i,hits[0])) }
            }
        }
        for i in old.indices where !result.contains(where: { $0.0 == i }) {
            let a = old[i]
            guard let frame = a.frame, old.filter({ $0.frame == frame }).count == 1 else { continue }
            let hits = new.indices.filter { new[$0].frame == frame }
            guard hits.count == 1, let j = hits.first, !result.contains(where: { $0.1 == j }),
                  a.identifier == nil || new[j].identifier == nil || a.identifier == new[j].identifier else { continue }
            result.append((i,j))
        }
        if result.isEmpty, old.count == 1, new.count == 1,
           old[0].identifier == nil || new[0].identifier == nil {
            return [(0,0)]
        }
        return result
    }
}

extension VerifiedLayouts {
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
}

extension VerifiedLayouts {
    public mutating func copyGeometry(_ n: Int, from other: Self, frames: [Rect]) {
        guard let entry = other.entries[n], entry.ids.count == frames.count else { return }
        record(n,entry.screens,entry.ids,frames)
    }
}
