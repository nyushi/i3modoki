public struct ParkingCorner {
    public let x, y: Int

    // AX coordinates grow downwards. No other display can extend below this edge.
    public init?(_ screens: [Rect]) {
        guard let screen = screens.max(by: {
            ($0.y + $0.height, $0.x + $0.width) < ($1.y + $1.height, $1.x + $1.width)
        }) else { return nil }
        x = screen.x + screen.width - 1
        y = screen.y + screen.height - 1
    }

    public func contains(x: Int, y: Int) -> Bool {
        // Some apps keep 40 points of title bar inside the display.
        (x >= self.x - 39 && y >= self.y) || (x >= self.x && y >= self.y - 51)
    }
}

// Re-evaluate ownership on every delayed check, never from a stale switch.
public enum ConcealRepair: Equatable { case none, hideApp, parkWindow }

public func concealRepair(owner: Int?, shown: [Int], global: Bool, hidden: Bool,
                          ownedApp: Bool, allOffscreen: Bool, firstCheck: Bool) -> ConcealRepair {
    guard let owner, !shown.contains(owner), !global, !hidden else { return .none }
    if ownedApp && allOffscreen && firstCheck { return .hideApp }
    return .parkWindow
}
