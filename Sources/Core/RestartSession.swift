import Foundation

// A hash is only a hint within the same running application. Never match by
// process ID alone, window title, or the order returned by Accessibility.
public struct RunningWindow: Hashable, Codable {
    let pid: Int32
    let launched: Date
    let axHash: UInt
    public init(_ pid: Int32, _ launched: Date, _ axHash: UInt) {
        self.pid = pid
        self.launched = launched
        self.axHash = axHash
    }
}

public struct RestartSession: Codable {
    private struct Item: Codable {
        let key: RunningWindow?
        let workspace: Int
        let mode: WindowMode
        let floatingFrame: Rect?
    }
    private struct Layout: Codable {
        let area: Rect
        let frames: [Rect]
    }
    private let displays: DisplaySession
    private let items: [Item]
    private var layouts = [Int:Layout]()

    public init<ID>(spaces: Spaces<ID>, order: [ID], modes: [ID:WindowMode],
                    adjusted: VerifiedLayouts<ID>, floatingFrame: (ID) -> Rect? = { _ in nil },
                    key: (ID) -> RunningWindow?) {
        displays = spaces.displaySession
        items = order.map { id in
            let mode = modes[id] ?? .tiled
            return Item(key: key(id), workspace: spaces.owner[id] ?? spaces.current, mode: mode,
                        floatingFrame: mode.isFloating ? floatingFrame(id) : nil)
        }
        for n in workspaceNumbers {
            let group = order.filter { spaces.owner[$0] == n && modes[$0]?.isFloating != true }
            guard !group.isEmpty, let area = adjusted.area(n, ids: group),
                  let frames = adjusted.restored(n, [area], group) else { continue }
            layouts[n] = Layout(area: area, frames: frames)
        }
    }

    public func resume<ID>(spaces: inout Spaces<ID>, order: inout [ID], modes: inout [ID:WindowMode],
                           adjusted: inout VerifiedLayouts<ID>, restoreFloat: (ID, Rect) -> Void = { _,_ in },
                           key: (ID) -> RunningWindow?) -> Bool {
        let live = Dictionary(grouping: order, by: key)
        let counts = Dictionary(grouping: items, by: \.key)
        var matched = [(Item, ID)]()
        for item in items {
            guard let k = item.key, counts[k]?.count == 1, let candidates = live[k],
                  candidates.count == 1, workspaceNumbers.contains(item.workspace) else { continue }
            matched.append((item, candidates[0]))
        }
        guard !matched.isEmpty, spaces.resume(displays) else { return false }
        let known = Set(matched.map { $0.1 })
        order = matched.map { $0.1 } + order.filter { !known.contains($0) }
        for (item, id) in matched {
            spaces.move(id, to: item.workspace)
            modes[id] = item.mode
            if item.mode.isFloating, let frame = item.floatingFrame, frame.validForRestart {
                restoreFloat(id, frame)
            }
        }
        for (n, layout) in layouts {
            let group = order.filter { spaces.owner[$0] == n && modes[$0]?.isFloating != true }
            // Even a replacement with the same window count invalidates the split.
            guard group.count == layout.frames.count, group.allSatisfy(known.contains),
                  layout.area.validForRestart, layout.frames.allSatisfy(\.validForRestart),
                  let tree = SplitTree.read(layout.frames, in: layout.area) else { continue }
            adjusted.record(n, [layout.area], group, layout.frames, tree: tree)
        }
        return true
    }
}

private extension Rect {
    var validForRestart: Bool {
        (-1_000_000...1_000_000).contains(x) && (-1_000_000...1_000_000).contains(y)
            && (1...1_000_000).contains(width) && (1...1_000_000).contains(height)
    }
}
