public struct SwitchQueue {
    private var pending: Int?
    public init() {}
    public mutating func request(_ n: Int) { pending = n }
    public mutating func take() -> Int? {
        defer { pending = nil }
        return pending
    }
}
public func canHideTogether(_ owners: [Int?], shown: [Int]) -> Bool {
    !owners.isEmpty && owners.allSatisfy { owner in owner.map { !shown.contains($0) } ?? false }
}

public enum HideDecision { case leaveHidden, claimBeforeRequest, park }
public func hideDecision(hidden: Bool?, owned: Bool) -> HideDecision {
    guard let hidden else { return owned ? .leaveHidden : .park }
    return hidden ? .leaveHidden : .claimBeforeRequest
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

// Only match windows from one process and one wake interval. Never use
// enumeration order to distinguish multiple terminal sessions.
public struct WakeIdentity {
    public let identifier: String?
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

extension Spaces {
    public var menuNumbers: String {
        shown.map { shown.count > 1 && $0 == current ? "[\($0)]" : String($0) }
            .joined(separator: " ")
    }

    public func indicatorIndices(after previous: Self, empty: Bool) -> [Int] {
        guard displays == previous.displays else { return [] }
        if current == previous.current && shown == previous.shown { return [focusedIndex] }
        if current == previous.current {
            // A display swap moves the current workspace without changing its number.
            return shown.indices.filter { shown[$0] != previous.shown[$0] }
        }
        return empty || focusedIndex != previous.focusedIndex ? [focusedIndex] : []
    }
}
